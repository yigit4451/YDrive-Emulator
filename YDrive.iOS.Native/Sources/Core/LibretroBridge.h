// ─────────────────────────────────────────────────────────────────────────────
//  LibretroBridge.h — Objective-C bridge between libretro C API and Swift
//
//  This header exposes a clean ObjC interface for the libretro core lifecycle.
//  The actual core symbol resolution is done in LibretroBridge.m.
//
//  When a libretro static library (.a) is linked into the project, define
//  YDRIVE_CORE_AVAILABLE=1 in Other C Flags (project.yml / Xcode build settings)
//  to activate the real implementation. Until then all calls are safe stubs.
// ─────────────────────────────────────────────────────────────────────────────

#ifndef LibretroBridge_h
#define LibretroBridge_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// ── Target Emulation Core (PicoDrive vs YD-Core v1.2.0) ──────────────────────
typedef NS_ENUM(NSInteger, YDriveEmulationCore) {
    YDriveEmulationCorePicoDrive NS_SWIFT_NAME(picoDrive) = 0,
    YDriveEmulationCoreYDCore    NS_SWIFT_NAME(ydCore)    = 1,
};

// ── Pixel format mirroring libretro RETRO_PIXEL_FORMAT_* constants ────────────
typedef NS_ENUM(NSInteger, YDrivePixelFormat) {
    YDrivePixelFormatTRGB1555 NS_SWIFT_NAME(trgb1555) = 0,
    YDrivePixelFormatXRGB8888 NS_SWIFT_NAME(xrgb8888) = 1,
    YDrivePixelFormatRGB565   NS_SWIFT_NAME(rgb565)   = 2,
};

// ── Frame data delivered per retro_run() cycle ────────────────────────────────
typedef struct {
    const void * _Nullable data;     // raw pixel pointer (may be NULL on dupe frame)
    unsigned int           width;
    unsigned int           height;
    size_t                 pitch;    // bytes per row
    YDrivePixelFormat      pixelFormat;
} YDriveVideoFrame;

// ── Callback block types ─────────────────────────────────────────────────────
typedef void (^YDriveVideoFrameCallback)(YDriveVideoFrame frame);
typedef void (^YDriveAudioPCMCallback)(const int16_t * _Nonnull data, size_t frames);

// ─────────────────────────────────────────────────────────────────────────────
/// Manages the full libretro core lifecycle on behalf of LibretroEmulatorEngine.
///
/// Thread safety: `loadGame:` and `unload` must be called from any single thread;
/// `runFrame` is called from the emulation background thread.
// ─────────────────────────────────────────────────────────────────────────────
__attribute__((swift_attr("@Sendable")))
@interface YDriveLibretroBridge : NSObject

/// Active emulation core to dispatch when `loadGameAtPath:error:` is called.
@property (nonatomic, assign) YDriveEmulationCore selectedCore;

/// YD-Core Experimental Settings (forwarded via RETRO_ENVIRONMENT_GET_VARIABLE).
@property (nonatomic, assign) BOOL fastMemoryEnabled;
@property (nonatomic, assign) BOOL audioInterpolationEnabled;
@property (nonatomic, assign) BOOL forceSixButtonPad;
@property (nonatomic, assign) BOOL segaCDExperimentalEnabled;

/// YES when the core should skip frame execution. Thread-safe atomic property.
@property (atomic, assign) BOOL isPaused;

/// YES when a core is loaded and a game has been successfully started.
@property (nonatomic, readonly) BOOL isRunning;

/// Geometry reported by the core after retro_load_game.
@property (nonatomic, readonly) unsigned int videoWidth;
@property (nonatomic, readonly) unsigned int videoHeight;
@property (nonatomic, readonly) float        aspectRatio;
@property (nonatomic, readonly) double       targetFPS;
@property (nonatomic, readonly) double       audioSampleRate;
@property (nonatomic, readonly) YDrivePixelFormat currentPixelFormat;

/// Called on the emulation thread each frame with the latest video data.
@property (nonatomic, copy, nullable) YDriveVideoFrameCallback onVideoFrame;

/// Called on the emulation thread when a batch of audio samples is ready.
@property (nonatomic, copy, nullable) YDriveAudioPCMCallback onAudioPCM;

/// TEMP diagnostics: called on the emulation thread the first time libretro's
/// per-frame input poll observes a freshly pressed button. `latencyMs` is the time
/// between `setButton:pressed:YES` and that poll.
@property (nonatomic, copy, nullable) void (^onInputPolled)(unsigned buttonID, double latencyMs);

/// TEMP diagnostics: single-line traces (button lifecycle summaries, slow retro_run calls).
@property (nonatomic, copy, nullable) void (^onInputTrace)(NSString *message);

/// Initialize the core. Returns YES on success.
/// `romPath` must be the full filesystem path to the ROM file.
- (BOOL)loadGameAtPath:(NSString *)romPath error:(NSError **)error;

/// Set the state of a specific RetroPad button (e.g. RETRO_DEVICE_ID_JOYPAD_A).
- (void)setButton:(unsigned)buttonID pressed:(BOOL)pressed;

/// Run exactly one emulation frame. Call from a background thread at targetFPS cadence.
- (void)runFrame;

/// Stop emulation, unload game, and release core resources.
- (void)unload;

/// Reset the emulation core
- (void)reset;

/// Save the current emulation state
- (NSData * _Nullable)saveState;

/// Load a previously saved emulation state
- (BOOL)loadState:(NSData *)data;

@end

/// TEMP diagnostics: video presentation correlation (see LibretroBridge.m).
FOUNDATION_EXPORT uint64_t YDriveCurrentFrameIndex(void);
FOUNDATION_EXPORT void YDriveNotePresented(uint64_t producedFrame, uint64_t presentedUptimeNs);

NS_ASSUME_NONNULL_END

#endif /* LibretroBridge_h */
