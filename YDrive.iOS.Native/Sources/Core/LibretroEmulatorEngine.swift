// ─────────────────────────────────────────────────────────────────────────────
//  LibretroEmulatorEngine.swift
//  YDrive iOS Native
//
//  Manages the full emulator lifecycle:
//    ROM path → ObjC bridge → retro_init/load/run → frame callback → Metal
//
//  The emulation loop runs on a dedicated serial background DispatchQueue.
//  All @Published state updates are dispatched to the main actor.
//  The main thread / SwiftUI thread is NEVER blocked.
// ─────────────────────────────────────────────────────────────────────────────

import Foundation
import UIKit
import os

private let log = Logger(subsystem: "com.yigit.ydrive", category: "EmulatorEngine")

// ── Frame buffer passed to MetalEmulatorView ──────────────────────────────────
struct EmulatorFrame: Sendable {
    /// Raw pixel data. May be nil on duplicate frames (libretro spec).
    let data: Data?
    let width: Int
    let height: Int
    /// Bytes per row (may be wider than width * bytesPerPixel due to padding)
    let pitch: Int
    let pixelFormat: YDrivePixelFormat
    /// TEMP diagnostics: value of the bridge's retro_run counter when this frame was produced.
    var producedFrame: UInt64 = 0
}

/// Consumer protocol for direct, zero-delay video frame delivery from the emulation queue to Metal
protocol VideoFrameConsumer: AnyObject, Sendable {
    func enqueueFrame(_ frame: EmulatorFrame)
}

// ─────────────────────────────────────────────────────────────────────────────
@MainActor
final class LibretroEmulatorEngine: ObservableObject {

    /// Single shared serial queue for all libretro C core operations across the entire app lifecycle.
    /// Because the statically linked libretro core has global C state, serializing all load, runFrame,
    /// and unload calls on one queue guarantees two sessions can never race or overlap.
    private static let sharedEmulationQueue = DispatchQueue(
        label: "com.yigit.ydrive.emulation.serial",
        qos: .userInteractive
    )

    // ── Video delivery hub (thread-safe, eliminates main-thread hopping) ───────
    private final class VideoFrameHub: @unchecked Sendable {
        private let lock = NSLock()
        private var _consumer: (any VideoFrameConsumer)?
        private var _latestFrame: EmulatorFrame?
        private var _frameCount: Int = 0
        private var _lastFPSTime: Date = Date()
        private var _fps: Double = 0.0

        var consumer: (any VideoFrameConsumer)? {
            get {
                lock.lock()
                defer { lock.unlock() }
                return _consumer
            }
            set {
                lock.lock()
                _consumer = newValue
                lock.unlock()
            }
        }

        var latestFrame: EmulatorFrame? {
            lock.lock()
            defer { lock.unlock() }
            return _latestFrame
        }

        var fps: Double {
            lock.lock()
            defer { lock.unlock() }
            return _fps
        }

        func handleFrame(_ ef: EmulatorFrame) {
            lock.lock()
            _latestFrame = ef
            let cons = _consumer
            _frameCount += 1
            let now = Date()
            let elapsed = now.timeIntervalSince(_lastFPSTime)
            if elapsed >= 1.0 {
                _fps = Double(_frameCount) / elapsed
                _frameCount = 0
                _lastFPSTime = now
            }
            lock.unlock()

            cons?.enqueueFrame(ef)
        }

        func resetFPS() {
            lock.lock()
            _frameCount = 0
            _lastFPSTime = Date()
            _fps = 0.0
            lock.unlock()
        }
    }

    private let videoHub = VideoFrameHub()

    /// Direct consumer for video frames (MetalCoordinator)
    var videoFrameConsumer: (any VideoFrameConsumer)? {
        get { videoHub.consumer }
        set { videoHub.consumer = newValue }
    }

    // ── Public state ─────────────────────────────────────────────────────────
    @Published private(set) var isRunning   = false
    @Published private(set) var isPaused    = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var coreAvailable = false
    @Published private(set) var activeCoreType: EmulationCoreType = .picodrive

    /// Latest rendered frame — queried for screenshots (thread-safe, not published to prevent 60fps view invalidations)
    var currentFrame: EmulatorFrame? {
        videoHub.latestFrame
    }
    
    /// Current frames per second
    var currentFPS: Double {
        videoHub.fps
    }
    
    var isAudioEnabled = true {
        didSet {
            if isAudioEnabled {
                if isRunning && !isPaused {
                    audioEngine.start(sampleRate: bridge.audioSampleRate)
                }
            } else {
                audioEngine.stop()
            }
        }
    }

    /// Geometry reported by the core
    private(set) var videoWidth:  Int   = 320
    private(set) var videoHeight: Int   = 224
    private(set) var aspectRatio: Float = 4.0 / 3.0
    private(set) var targetFPS:   Double = 60.0
    private(set) var currentRomPath: String?

    // ── Private ──────────────────────────────────────────────────────────────
    private let bridge     = YDriveLibretroBridge()
    private let audioEngine = YDriveAudioEngine()
    private var emulationQueue: DispatchQueue?
    private var frameTimer: DispatchSourceTimer?
    /// True between start() and the moment the core finished loading (or failed).
    private var isStarting = false
    /// Incremented on every start()/stop() so late async completions can detect they are stale.
    private var sessionID = 0

    // ─────────────────────────────────────────────────────────────────────────
    init() {
        log.info("[ENGINE] LibretroEmulatorEngine initialized")
    }

    // ─────────────────────────────────────────────────────────────────────────
    /// Load ROM (and optional save state) and start emulation.
    ///
    /// - Parameters:
    ///   - romPath: Full filesystem path to the ROM file.
    ///   - initialSaveSlot: Optional save slot to restore immediately after ROM load (e.g. from "Continue Playing").
    ///   - onReady: Optional MainActor callback invoked once loading succeeds or fails.
    func start(
        romPath: String,
        initialSaveSlot: Int? = nil,
        onReady: (@MainActor @Sendable (Bool) -> Void)? = nil
    ) {
        if isRunning {
            onReady?(true)
            return
        }
        guard !isStarting else { return }
        isStarting = true
        sessionID += 1
        let session = sessionID
        errorMessage = nil
        currentRomPath = romPath

        // Read persistent Experimental Settings (PicoDrive vs YD-Core v1.2.0)
        let settings = CoreSettings.current()
        let ext = URL(fileURLWithPath: romPath).pathExtension.lowercased()
        let isCueOrIso = (ext == "cue" || ext == "iso")
        let isChdOr32X = (ext == "chd" || ext == "32x")
        let effectiveCore: EmulationCoreType
        if settings.selectedCore == .ydCore && !isChdOr32X && (!isCueOrIso || settings.segaCDExperimental) {
            effectiveCore = .ydCore
        } else {
            effectiveCore = .picodrive
        }
        self.activeCoreType               = effectiveCore
        bridge.selectedCore               = (effectiveCore == .ydCore) ? .ydCore : .picoDrive
        bridge.fastMemoryEnabled          = settings.fastMemory
        bridge.audioInterpolationEnabled  = settings.audioInterpolation
        bridge.forceSixButtonPad          = settings.forceSixButton
        bridge.segaCDExperimentalEnabled  = settings.segaCDExperimental
        bridge.isPaused                   = false

        // Resolve optional save state file path before entering background queue
        var resolvedSaveURL: URL? = nil
        if let slot = initialSaveSlot {
            let primaryURL = saveStateURL(for: romPath, slot: slot)
            if FileManager.default.fileExists(atPath: primaryURL.path) {
                resolvedSaveURL = primaryURL
            } else if effectiveCore == .picodrive,
                      let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let legacyURL = docs
                    .appendingPathComponent("Saves")
                    .appendingPathComponent("\(romPath.replacingOccurrences(of: "/", with: "_"))_slot\(slot).state")
                if FileManager.default.fileExists(atPath: legacyURL.path) {
                    resolvedSaveURL = legacyURL
                }
            }
        }
        let initialSaveURL = resolvedSaveURL

        log.info("[ENGINE] start() — ROM: \(romPath, privacy: .public), Core: \(settings.selectedCore.rawValue, privacy: .public), initialSlot: \(initialSaveSlot ?? -1)")

        // Wire up video callback before loadGame
        let hub = self.videoHub
        bridge.onVideoFrame = { @Sendable frame in
            // This is called on the emulation queue — copy data immediately
            // so the raw pointer is safe to hand off across threads.
            let copied: Data?
            if let ptr = frame.data {
                let byteCount = Int(frame.height) * frame.pitch
                copied = byteCount > 0 ? Data(bytes: ptr, count: byteCount) : nil
            } else {
                copied = nil   // duplicate frame — Metal can reuse last texture
            }

            let ef = EmulatorFrame(
                data:        copied,
                width:       Int(frame.width),
                height:      Int(frame.height),
                pitch:       Int(frame.pitch),
                pixelFormat: frame.pixelFormat,
                producedFrame: YDriveCurrentFrameIndex()
            )

            hub.handleFrame(ef)
        }
        
        bridge.onAudioPCM = { [weak audioEngine] data, frames in
            audioEngine?.pushAudio(data: data, frames: frames)
        }

        // TEMP diagnostics: press -> libretro poll latency.
        bridge.onInputPolled = { @Sendable buttonID, latencyMs in
            InputLatencyProbe.log(String(format: "poll   id=%u press→poll=%.2fms", buttonID, latencyMs))
        }
        bridge.onInputTrace = { @Sendable message in
            InputLatencyProbe.log(message)
        }
        InputLatencyProbe.log("---- session start (v1.0.3 / \(settings.selectedCore.rawValue)) ----")

        // Use the single shared serial emulation queue so previous session unload()
        // always finishes before the next session's loadGame() begins.
        let queue = Self.sharedEmulationQueue
        self.emulationQueue = queue

        let bridgeRef = self.bridge

        queue.async { @Sendable in
            var ok = false
            var errorMessage: String = "Emulator core not available"
            do {
                try bridgeRef.loadGame(atPath: romPath)
                ok = true
            } catch {
                errorMessage = error.localizedDescription
            }
            let finalError = errorMessage

            if ok {
                // Step one initial frame so core memory/VDP are initialized before restoring state or displaying
                bridgeRef.runFrame()

                if let saveURL = initialSaveURL {
                    if let data = try? Data(contentsOf: saveURL) {
                        let restored = bridgeRef.loadState(data)
                        log.info("[ENGINE] Initial save state restore (\(saveURL.lastPathComponent, privacy: .public)): \(restored)")
                        if restored {
                            bridgeRef.runFrame()
                        }
                    } else {
                        log.error("[ENGINE] Failed to read initial save state at: \(saveURL.path, privacy: .public)")
                    }
                }

                let w = Int(bridgeRef.videoWidth)
                let h = Int(bridgeRef.videoHeight)
                let ar = bridgeRef.aspectRatio
                let fps = bridgeRef.targetFPS
                
                log.info("[ENGINE] Core loaded — \(w)x\(h) @ \(fps, format: .fixed(precision: 2)) fps")
                
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // stop() was called while the core was still loading: tear it down again.
                    guard self.sessionID == session else {
                        queue.async { @Sendable in bridgeRef.unload() }
                        onReady?(false)
                        return
                    }
                    self.isStarting = false
                    self.isPaused   = false
                    bridgeRef.isPaused = false
                    self.videoWidth  = w
                    self.videoHeight = h
                    self.aspectRatio = ar
                    self.targetFPS   = fps
                    self.coreAvailable = true
                    self.isRunning   = true
                    
                    self.videoHub.resetFPS()
                    
                    if self.isAudioEnabled {
                        self.audioEngine.start(sampleRate: bridgeRef.audioSampleRate)
                    }
                    self.startFrameTimer(on: queue, bridge: bridgeRef)
                    onReady?(true)
                }
            } else {
                log.error("[ENGINE] Failed to load game: \(finalError, privacy: .public)")
                
                Task { @MainActor [weak self, finalError] in
                    guard let self, self.sessionID == session else {
                        onReady?(false)
                        return
                    }
                    self.isStarting = false
                    self.errorMessage = finalError
                    self.coreAvailable = false
                    onReady?(false)
                }
            }
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    /// Stop emulation and release core resources.
    func stop() {
        guard isRunning || isStarting else { return }
        log.info("[ENGINE] stop()")

        // Invalidate any load that is still in flight.
        sessionID += 1
        isStarting = false

        frameTimer?.cancel()
        frameTimer = nil
        isRunning  = false
        isPaused   = false

        audioEngine.stop()

        // Unload on the shared serial emulation queue
        let bridgeRef = bridge
        Self.sharedEmulationQueue.async { @Sendable in
            bridgeRef.unload()
        }
        emulationQueue = nil
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Input State
    // ─────────────────────────────────────────────────────────────────────────
    
    /// Called from SwiftUI to update input state
    func setButton(_ buttonID: UInt32, pressed: Bool) {
        // bridge.setButton modifies atomic bitmask, safe to call from main thread
        bridge.setButton(buttonID, pressed: pressed)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Game Lifecycle Actions
    // ─────────────────────────────────────────────────────────────────────────
    
    func setPaused(_ paused: Bool) {
        self.isPaused = paused
        // bridge.isPaused is an atomic property, safe to write from MainActor
        bridge.isPaused = paused
        
        if paused || !isAudioEnabled {
            audioEngine.stop()
        } else {
            audioEngine.start(sampleRate: bridge.audioSampleRate)
        }
    }
    
    func reset() {
        let bridgeRef = bridge
        emulationQueue?.async {
            bridgeRef.reset()
        }
    }
    
    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Save / Load States
    // ─────────────────────────────────────────────────────────────────────────
    
    nonisolated static func resolveGameFilePath(_ gameFileName: String, activeRomPath: String? = nil) -> String {
        if FileManager.default.fileExists(atPath: gameFileName) {
            return gameFileName
        }
        let name = (gameFileName as NSString).lastPathComponent
        if let active = activeRomPath,
           (active as NSString).lastPathComponent == name,
           FileManager.default.fileExists(atPath: active) {
            return active
        }
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return gameFileName
        }
        let romsDir = docs.appendingPathComponent("ROM's", isDirectory: true)
        let parentName = ((gameFileName as NSString).deletingLastPathComponent as NSString).lastPathComponent
        if !parentName.isEmpty && parentName != "ROM's" {
            let directCandidate = romsDir.appendingPathComponent(parentName, isDirectory: true).appendingPathComponent(name).path
            if FileManager.default.fileExists(atPath: directCandidate) {
                return directCandidate
            }
        }
        if let enumerator = FileManager.default.enumerator(at: romsDir, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                if fileURL.lastPathComponent == name {
                    return fileURL.path
                }
            }
        }
        let rootCandidate = docs.appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: rootCandidate) {
            return rootCandidate
        }
        return activeRomPath ?? gameFileName
    }

    func resolveGameFilePath(_ gameFileName: String) -> String {
        Self.resolveGameFilePath(gameFileName, activeRomPath: currentRomPath)
    }

    private func getSavesDirectory(for gameFileName: String) -> URL {
        let resolvedPath = resolveGameFilePath(gameFileName)
        let gameURL = URL(fileURLWithPath: resolvedPath)
        let gameDir = gameURL.deletingLastPathComponent()
        if gameDir.path.contains("ROM's") && gameDir.lastPathComponent != "ROM's" {
            return gameDir
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let savesDir = docs.appendingPathComponent("Saves", isDirectory: true)
        if !FileManager.default.fileExists(atPath: savesDir.path) {
            try? FileManager.default.createDirectory(at: savesDir, withIntermediateDirectories: true)
        }
        return savesDir
    }
    
    private func saveStateURL(for gameFileName: String, slot: Int) -> URL {
        let resolvedPath = resolveGameFilePath(gameFileName)
        let suffix = (activeCoreType == .ydCore) ? "_ydcore.state" : ".state"
        let gameURL = URL(fileURLWithPath: resolvedPath)
        let gameDir = gameURL.deletingLastPathComponent()
        if gameDir.path.contains("ROM's") && gameDir.lastPathComponent != "ROM's" {
            return gameDir.appendingPathComponent("slot\(slot)\(suffix)")
        }
        let safeName = resolvedPath.replacingOccurrences(of: "/", with: "_")
        return getSavesDirectory(for: resolvedPath).appendingPathComponent("\(safeName)_slot\(slot)\(suffix)")
    }
    
    func hasSaveState(for gameFileName: String, slot: Int) -> Bool {
        let url = saveStateURL(for: gameFileName, slot: slot)
        if FileManager.default.fileExists(atPath: url.path) {
            return true
        }
        if activeCoreType == .picodrive,
           let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let legacyURL = docs.appendingPathComponent("Saves").appendingPathComponent("\(gameFileName.replacingOccurrences(of: "/", with: "_"))_slot\(slot).state")
            if FileManager.default.fileExists(atPath: legacyURL.path) {
                return true
            }
        }
        return false
    }
    
    func getSaveStateDate(for gameFileName: String, slot: Int) -> Date? {
        let url = saveStateURL(for: gameFileName, slot: slot)
        if let attr = try? FileManager.default.attributesOfItem(atPath: url.path) {
            return attr[.modificationDate] as? Date
        }
        if activeCoreType == .picodrive,
           let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let legacyURL = docs.appendingPathComponent("Saves").appendingPathComponent("\(gameFileName.replacingOccurrences(of: "/", with: "_"))_slot\(slot).state")
            let attr = try? FileManager.default.attributesOfItem(atPath: legacyURL.path)
            return attr?[.modificationDate] as? Date
        }
        return nil
    }

    func screenshotURL(for gameFileName: String, slot: Int) -> URL {
        let stateURL = saveStateURL(for: gameFileName, slot: slot)
        return stateURL.deletingPathExtension().appendingPathExtension("jpg")
    }

    func saveTitleURL(for gameFileName: String, slot: Int) -> URL {
        let stateURL = saveStateURL(for: gameFileName, slot: slot)
        return stateURL.deletingPathExtension().appendingPathExtension("title")
    }

    func loadSaveTitle(for gameFileName: String, slot: Int) -> String? {
        let primaryURL = saveTitleURL(for: gameFileName, slot: slot)
        var candidates: [URL] = [primaryURL]

        if activeCoreType == .picodrive {
            let resolvedPath = resolveGameFilePath(gameFileName)
            let gameDir = URL(fileURLWithPath: resolvedPath).deletingLastPathComponent()
            candidates.append(gameDir.appendingPathComponent("slot\(slot).title"))
            if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let safeName = resolvedPath.replacingOccurrences(of: "/", with: "_")
                candidates.append(docs.appendingPathComponent("Saves").appendingPathComponent("\(safeName)_slot\(slot).title"))
            }
        }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let raw = try? String(contentsOf: url, encoding: .utf8) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    func setSaveTitle(_ title: String?, for gameFileName: String, slot: Int) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetURL = saveTitleURL(for: gameFileName, slot: slot)

        if trimmed.isEmpty {
            try? FileManager.default.removeItem(at: targetURL)
            let resolvedPath = resolveGameFilePath(gameFileName)
            let gameDir = URL(fileURLWithPath: resolvedPath).deletingLastPathComponent()
            let suffix = (activeCoreType == .ydCore) ? "_ydcore.title" : ".title"
            try? FileManager.default.removeItem(at: gameDir.appendingPathComponent("slot\(slot)\(suffix)"))
            if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let safeName = resolvedPath.replacingOccurrences(of: "/", with: "_")
                try? FileManager.default.removeItem(at: docs.appendingPathComponent("Saves").appendingPathComponent("\(safeName)_slot\(slot)\(suffix)"))
            }
        } else {
            try? FileManager.default.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? trimmed.write(to: targetURL, atomically: true, encoding: .utf8)
        }
    }

    func nextAvailableSaveSlot(for gameFileName: String) -> Int {
        let resolvedPath = resolveGameFilePath(gameFileName)
        let expectYdCore = (activeCoreType == .ydCore)
        let gameDir = URL(fileURLWithPath: resolvedPath).deletingLastPathComponent()
        var usedSlots = Set<Int>()

        if let files = try? FileManager.default.contentsOfDirectory(atPath: gameDir.path) {
            for file in files where file.hasPrefix("slot") {
                let isYd = file.hasSuffix("_ydcore.state")
                let isPico = file.hasSuffix(".state") && !isYd
                guard (expectYdCore && isYd) || (!expectYdCore && isPico) else { continue }
                let numStr = file
                    .replacingOccurrences(of: "slot", with: "")
                    .replacingOccurrences(of: "_ydcore.state", with: "")
                    .replacingOccurrences(of: ".state", with: "")
                if let slot = Int(numStr), slot >= 0 {
                    usedSlots.insert(slot)
                }
            }
        }

        if !expectYdCore, let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let savesDir = docs.appendingPathComponent("Saves", isDirectory: true)
            let safeName = resolvedPath.replacingOccurrences(of: "/", with: "_")
            if let files = try? FileManager.default.contentsOfDirectory(atPath: savesDir.path) {
                for file in files where file.hasPrefix("\(safeName)_slot") && file.hasSuffix(".state") && !file.hasSuffix("_ydcore.state") {
                    let numStr = file
                        .replacingOccurrences(of: "\(safeName)_slot", with: "")
                        .replacingOccurrences(of: ".state", with: "")
                    if let slot = Int(numStr), slot >= 0 {
                        usedSlots.insert(slot)
                    }
                }
            }
        }

        var candidate = 0
        while usedSlots.contains(candidate) {
            candidate += 1
        }
        return candidate
    }

    func loadScreenshot(for gameFileName: String, slot: Int) -> UIImage? {
        let primaryJpg = screenshotURL(for: gameFileName, slot: slot)
        if FileManager.default.fileExists(atPath: primaryJpg.path),
           let img = UIImage(contentsOfFile: primaryJpg.path) {
            return img
        }
        let primaryPng = primaryJpg.deletingPathExtension().appendingPathExtension("png")
        if FileManager.default.fileExists(atPath: primaryPng.path),
           let img = UIImage(contentsOfFile: primaryPng.path) {
            return img
        }

        if activeCoreType == .picodrive {
            let resolvedPath = resolveGameFilePath(gameFileName)
            let gameURL = URL(fileURLWithPath: resolvedPath)
            let gameDir = gameURL.deletingLastPathComponent()
            let altJpg = gameDir.appendingPathComponent("slot\(slot).jpg")
            if FileManager.default.fileExists(atPath: altJpg.path),
               let img = UIImage(contentsOfFile: altJpg.path) {
                return img
            }
            let altPng = gameDir.appendingPathComponent("slot\(slot).png")
            if FileManager.default.fileExists(atPath: altPng.path),
               let img = UIImage(contentsOfFile: altPng.path) {
                return img
            }
        }
        return nil
    }

    func saveState(for gameFileName: String, slot: Int) async -> Bool {
        log.info("[ENGINE] Requesting save state for slot \(slot)")
        let url = saveStateURL(for: gameFileName, slot: slot)
        let shotURL = screenshotURL(for: gameFileName, slot: slot)
        let capturedImage = currentFrame.flatMap { ScreenshotGenerator.generateScreenshotImage(from: $0) }
        
        let bridgeRef = bridge
        return await withCheckedContinuation { continuation in
            Self.sharedEmulationQueue.async {
                guard let data = bridgeRef.saveState() else {
                    continuation.resume(returning: false)
                    return
                }
                do {
                    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                    if let img = capturedImage,
                       let imgData = img.jpegData(compressionQuality: 0.85) ?? img.pngData() {
                        try? imgData.write(to: shotURL, options: .atomic)
                    }
                    continuation.resume(returning: true)
                } catch {
                    log.error("[ENGINE] Failed to write save state: \(error.localizedDescription, privacy: .public)")
                    continuation.resume(returning: false)
                }
            }
        }
    }
    
    func loadState(for gameFileName: String, slot: Int) async -> Bool {
        log.info("[ENGINE] Requesting load state for slot \(slot)")
        var url = saveStateURL(for: gameFileName, slot: slot)
        if !FileManager.default.fileExists(atPath: url.path) && activeCoreType == .picodrive {
            if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                let legacyURL = docs.appendingPathComponent("Saves").appendingPathComponent("\(gameFileName.replacingOccurrences(of: "/", with: "_"))_slot\(slot).state")
                if FileManager.default.fileExists(atPath: legacyURL.path) {
                    url = legacyURL
                }
            }
        }
        
        let bridgeRef = bridge
        let targetURL = url
        return await withCheckedContinuation { continuation in
            Self.sharedEmulationQueue.async {
                guard let data = try? Data(contentsOf: targetURL) else {
                    log.error("[ENGINE] Save state file not found at: \(targetURL.path, privacy: .public)")
                    continuation.resume(returning: false)
                    return
                }
                let success = bridgeRef.loadState(data)
                continuation.resume(returning: success)
            }
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Private — frame timing loop
    // ─────────────────────────────────────────────────────────────────────────

    private func startFrameTimer(on queue: DispatchQueue, bridge: YDriveLibretroBridge) {
        frameTimer?.cancel()
        frameTimer = nil

        let fps  = targetFPS > 0 ? targetFPS : 60.0
        let interval = DispatchTimeInterval.nanoseconds(Int(1_000_000_000.0 / fps))

        let bridgeRef = bridge

        // Use normal DispatchSource timer (without .strict) with 1ms leeway to avoid
        // kernel thread-starvation bursts and catch-up stutters that freeze the UI thread.
        let timer = DispatchSource.makeTimerSource(flags: [], queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(1))
        timer.setEventHandler { @Sendable in
            guard !bridgeRef.isPaused else { return }
            bridgeRef.runFrame()
        }
        timer.resume()
        self.frameTimer = timer
        log.info("[ENGINE] Frame timer started at \(fps, format: .fixed(precision: 2)) fps")
    }

}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Screenshot Generator
// ─────────────────────────────────────────────────────────────────────────────
enum ScreenshotGenerator {
    static func generateScreenshotImage(from frame: EmulatorFrame) -> UIImage? {
        guard let data = frame.data else { return nil }
        
        let w = frame.width
        let h = frame.height
        let pitch = frame.pitch
        let format = frame.pixelFormat
        
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        
        let dest = UnsafeMutablePointer<UInt32>.allocate(capacity: w * h)
        defer { dest.deallocate() }
        
        switch format {
        case .xrgb8888:
            data.withUnsafeBytes { ptr in
                dest.update(from: ptr.bindMemory(to: UInt32.self).baseAddress!, count: w * h)
            }
        case .rgb565:
            data.withUnsafeBytes { src in
                let src16 = src.bindMemory(to: UInt16.self)
                for y in 0..<h {
                    let rowSrc = src16.baseAddress!.advanced(by: y * (pitch / 2))
                    let rowDst = dest.advanced(by: y * w)
                    for x in 0..<w {
                        let p  = rowSrc[x]
                        let r5 = UInt32((p >> 11) & 0x1F)
                        let g6 = UInt32((p >> 5)  & 0x3F)
                        let b5 = UInt32( p         & 0x1F)
                        let r8 = (r5 << 3) | (r5 >> 2)
                        let g8 = (g6 << 2) | (g6 >> 4)
                        let b8 = (b5 << 3) | (b5 >> 2)
                        rowDst[x] = 0xFF000000 | (r8 << 16) | (g8 << 8) | b8
                    }
                }
            }
        case .trgb1555:
            data.withUnsafeBytes { src in
                let src16 = src.bindMemory(to: UInt16.self)
                for y in 0..<h {
                    let rowSrc = src16.baseAddress!.advanced(by: y * (pitch / 2))
                    let rowDst = dest.advanced(by: y * w)
                    for x in 0..<w {
                        let p  = rowSrc[x]
                        let r5 = UInt32((p >> 10) & 0x1F)
                        let g5 = UInt32((p >> 5)  & 0x1F)
                        let b5 = UInt32( p         & 0x1F)
                        let r8 = (r5 << 3) | (r5 >> 2)
                        let g8 = (g5 << 3) | (g5 >> 2)
                        let b8 = (b5 << 3) | (b5 >> 2)
                        rowDst[x] = 0xFF000000 | (r8 << 16) | (g8 << 8) | b8
                    }
                }
            }
        @unknown default:
            return nil
        }
        
        guard let context = CGContext(data: dest,
                                      width: w,
                                      height: h,
                                      bitsPerComponent: 8,
                                      bytesPerRow: w * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo),
              let cgImage = context.makeImage() else { return nil }
              
        return UIImage(cgImage: cgImage)
    }
}
