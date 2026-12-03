import SwiftUI
import UniformTypeIdentifiers
import PhotosUI

let romUTTypes: [UTType] = [
    UTType(filenameExtension: "md"),
    UTType(filenameExtension: "bin"),
    UTType(filenameExtension: "gen"),
    UTType(filenameExtension: "smd"),
    UTType(filenameExtension: "zip"),
    UTType(filenameExtension: "chd"),
    UTType(filenameExtension: "32x"),
    UTType(filenameExtension: "sms"),
    UTType(filenameExtension: "gg"),
    UTType(filenameExtension: "iso"),
    UTType(filenameExtension: "cue"),
].compactMap { $0 }

private enum LibraryConsoleTab: String, Hashable, Identifiable {
    case all
    case genesis
    case masterSystem
    case segaCD

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return LocalizationHelper.string("library.console.all", default: "All")
        case .genesis:
            return "SEGA Genesis"
        case .masterSystem:
            return "SEGA Master System"
        case .segaCD:
            return "SEGA CD"
        }
    }

    var shortTitle: String {
        switch self {
        case .all:
            return LocalizationHelper.string("library.console.all", default: "All")
        case .genesis:
            return "Genesis"
        case .masterSystem:
            return "Master System"
        case .segaCD:
            return "SEGA CD"
        }
    }

    var consoleFilterName: String? {
        switch self {
        case .all:
            return nil
        case .genesis:
            return "SEGA Genesis"
        case .masterSystem:
            return "SEGA Master System"
        case .segaCD:
            return "SEGA CD"
        }
    }
}

private struct ContinuePlayingItem: Identifiable, Hashable {
    var id: UUID { game.id }
    let game: GameItem
    let slot: Int
    let date: Date
    let thumbnailPath: String?
}

private struct GameLaunchRequest: Identifiable, Equatable {
    let id = UUID()
    let game: GameItem
    let initialSaveSlot: Int?
}

private struct DockLiquidGlassCapsuleModifier: ViewModifier {
    var interactive: Bool = true

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if interactive {
                content
                    .glassEffect(.regular.interactive(), in: Capsule())
            } else {
                content
                    .glassEffect(.regular, in: Capsule())
            }
        } else {
            fallbackContent(content)
        }
        #else
        fallbackContent(content)
        #endif
    }

    private func fallbackContent(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.45), Color.white.opacity(0.08), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 5)
    }
}

private struct DockLiquidGlassCircleModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            fallbackContent(content)
        }
        #else
        fallbackContent(content)
        #endif
    }

    private func fallbackContent(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: Circle())
            .overlay(
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.45), Color.white.opacity(0.08), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 5)
    }
}

private struct SaveCardLiquidGlassBarModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular, in: Rectangle())
        } else {
            fallbackContent(content)
        }
        #else
        fallbackContent(content)
        #endif
    }

    private func fallbackContent(_ content: Content) -> some View {
        content
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(height: 0.75)
            }
    }
}

private struct LibraryScrollOffsetPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct LibraryScrollOffsetTrackerModifier: ViewModifier {
    let onChange: (CGFloat) -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    max(0, geo.contentOffset.y + geo.contentInsets.top)
                } action: { _, newOffset in
                    onChange(newOffset)
                }
        } else {
            content
                .coordinateSpace(name: "libraryScrollSpace")
                .onPreferenceChange(LibraryScrollOffsetPreferenceKey.self) { offset in
                    onChange(max(0, offset))
                }
        }
    }
}

struct GameLibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var envColorScheme
    @StateObject private var viewModel = GameLibraryViewModel()
    @ObservedObject private var quickActionManager = QuickActionManager.shared

    @AppStorage("appTheme") private var appTheme = "system"
    @AppStorage("libraryViewMode") private var viewMode = "grid" // "grid" or "list"
    @AppStorage("lastPlayedFileName") private var lastPlayedFileName = ""
    @AppStorage(CoreSettings.enableExperimentalKey) private var enableExperimentalCore = false

    @State private var selectedConsole: LibraryConsoleTab = .all
    @State private var isSearchExpanded = false
    @FocusState private var isSearchFocused: Bool
    @State private var saveStates: [ContinuePlayingItem] = []
    @State private var scrolledConsoles: Set<LibraryConsoleTab> = []

    @State private var showingRenameAlert = false
    @State private var renameTarget: GameItem?
    @State private var renameText = ""
    @State private var showingDeleteAlert = false
    @State private var gameToDelete: GameItem?
    @State private var launchRequest: GameLaunchRequest?
    @State private var showingDetailsForGame: GameItem?
    @State private var showingSettings = false
    
    @State private var selectedCoverItem: PhotosPickerItem?
    @State private var coverTarget: GameItem?
    @State private var showingCoverPicker = false
    @StateObject private var shareManager = RomShareManager.shared

    private var availableConsoles: [LibraryConsoleTab] {
        var tabs: [LibraryConsoleTab] = [.all, .genesis, .masterSystem]
        if enableExperimentalCore {
            tabs.append(.segaCD)
        }
        return tabs
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private var colorScheme: ColorScheme? {
        switch appTheme {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    private let columns = [
        GridItem(.adaptive(minimum: 155, maximum: 195), spacing: 16)
    ]

    /// Red gallery icon with an xmark at its bottom-right corner, used for "Remove Artwork" in the card menu.
    private static let removeArtworkIcon: UIImage = {
        let photoCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        let xCfg = UIImage.SymbolConfiguration(pointSize: 9, weight: .bold)
        let photo = UIImage(systemName: "photo.on.rectangle", withConfiguration: photoCfg)?
            .withTintColor(.systemRed, renderingMode: .alwaysOriginal)
        let xmark = UIImage(systemName: "xmark", withConfiguration: xCfg)?
            .withTintColor(.systemRed, renderingMode: .alwaysOriginal)
        guard let photo, let xmark else { return UIImage() }
        let canvasWidth = photo.size.width + 4
        let canvasHeight = photo.size.height + 4
        let size = CGSize(width: canvasWidth, height: canvasHeight)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            photo.draw(at: CGPoint(x: 0, y: 0))
            let xPos = canvasWidth - xmark.size.width
            let yPos = canvasHeight - xmark.size.height
            xmark.draw(at: CGPoint(x: xPos, y: yPos))
        }
        return img.withRenderingMode(.alwaysOriginal)
    }()

    var body: some View {
        NavigationStack {
            mainContent
                .navigationTitle(selectedConsole.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showingSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.title3.weight(.medium))
                        }
                        .tint(Color.accentColor)
                        .accessibilityLabel(NSLocalizedString("settings", comment: ""))
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            viewModel.isFilePickerPresented = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.title3.weight(.bold))
                        }
                        .tint(Color.accentColor)
                        .accessibilityLabel(Text(NSLocalizedString("library.add_rom", comment: "")))
                    }
                }
            .fileImporter(
                    isPresented: $viewModel.isFilePickerPresented,
                    allowedContentTypes: romUTTypes.isEmpty ? [.data] : romUTTypes,
                    allowsMultipleSelection: true
                ) { result in
                    if case .success(let urls) = result {
                        urls.forEach { viewModel.addRom(url: $0) }
                        quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                    }
                }
                .alert("Rename", isPresented: $showingRenameAlert) {
                    TextField("New name", text: $renameText)
                    Button("Save") {
                        if let game = renameTarget, !renameText.isEmpty {
                            viewModel.renameGame(game, to: renameText)
                            quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .alert(LocalizationHelper.string("confirm_delete", default: "Are you sure you want to delete?"), isPresented: $showingDeleteAlert) {
                    Button(LocalizationHelper.string("cancel", default: "Cancel"), role: .cancel) { }
                    Button(LocalizationHelper.string("delete", default: "Delete"), role: .destructive) {
                        if let game = gameToDelete {
                            viewModel.deleteGame(game)
                            quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                        }
                    }
                } message: {
                    if let game = gameToDelete {
                        Text(LocalizationHelper.format("library.delete_confirm_named", game.title))
                    } else {
                        Text(LocalizationHelper.string("confirm_delete", default: "Are you sure you want to delete this?"))
                    }
                }
                .overlay {
                    if shareManager.isArchiving {
                        ShareLoadingHUD()
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: shareManager.isArchiving)
                .fullScreenCover(item: $launchRequest) { request in
                    EmulatorView(
                        game: request.game,
                        viewModel: viewModel,
                        initialSaveSlot: request.initialSaveSlot
                    )
                    .defersSystemGestures(on: .bottom)
                    .persistentSystemOverlays(.hidden)
                    .preferredColorScheme(colorScheme)
                }
                .sheet(item: $showingDetailsForGame) { game in
                    GameDetailView(initialGame: game, viewModel: viewModel)
                        .defersSystemGestures(on: [])
                        .preferredColorScheme(colorScheme)
                }
                .sheet(item: $shareManager.shareItem) { item in
                    ActivityViewController(activityItems: [item.url])
                        .ignoresSafeArea()
                }
                .sheet(isPresented: $showingSettings) {
                    NavigationStack {
                        SettingsView()
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button {
                                        showingSettings = false
                                    } label: {
                                        Image(systemName: "xmark")
                                            .fontWeight(.semibold)
                                    }
                                    .accessibilityLabel(NSLocalizedString("close", comment: ""))
                                    .tint(.primary)
                                }
                            }
                    }
                    .id(appTheme)
                    .presentationDetents([.large])
                    .defersSystemGestures(on: [])
                    .persistentSystemOverlays(.automatic)
                    .preferredColorScheme(AppThemeManager.colorScheme(for: appTheme))
                    .onAppear {
                        AppThemeManager.applyInterfaceStyle(for: appTheme)
                    }
                    .onChange(of: appTheme) { _, newTheme in
                        AppThemeManager.applyInterfaceStyle(for: newTheme)
                    }
                }
                .photosPicker(isPresented: $showingCoverPicker, selection: $selectedCoverItem, matching: .images, photoLibrary: .shared())
                .onChange(of: selectedCoverItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        if let data = try? await newItem.loadTransferable(type: Data.self),
                           let game = coverTarget {
                            viewModel.updateCoverImageData(for: game, imageData: data)
                        }
                        selectedCoverItem = nil
                        coverTarget = nil
                    }
                }
                .onChange(of: quickActionManager.targetGameFileName) { _, fileName in
                    guard let fileName, !fileName.isEmpty else { return }
                    if let game = viewModel.games.first(where: { $0.fileName == fileName }) {
                        launchGame(game)
                        lastPlayedFileName = game.fileName
                    }
                    quickActionManager.targetGameFileName = nil
                }
                .onChange(of: quickActionManager.shouldOpenAddRom) { _, shouldOpen in
                    if shouldOpen {
                        viewModel.isFilePickerPresented = true
                        quickActionManager.shouldOpenAddRom = false
                    }
                }
                .onChange(of: launchRequest) { _, newRequest in
                    if let newRequest {
                        isSearchFocused = false
                        lastPlayedFileName = newRequest.game.fileName
                        quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: newRequest.game.fileName)
                    } else {
                        refreshSaveStates()
                        refreshSystemGesturePreferences()
                    }
                }
                .onChange(of: viewModel.games) { _, _ in
                    refreshSaveStates()
                }
                .onChange(of: enableExperimentalCore) { _, isEnabled in
                    if !isEnabled && selectedConsole == .segaCD {
                        selectedConsole = .all
                    }
                    refreshSaveStates()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        viewModel.syncWithDocumentsDirectory()
                        quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                        refreshSaveStates()
                    }
                }
                .onAppear {
                    viewModel.syncWithDocumentsDirectory()
                    quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                    refreshSaveStates()
                    refreshSystemGesturePreferences()
                    // Check if a shortcut was queued before view mounted
                    if let target = quickActionManager.targetGameFileName,
                       let game = viewModel.games.first(where: { $0.fileName == target }) {
                        launchGame(game)
                        lastPlayedFileName = game.fileName
                        quickActionManager.targetGameFileName = nil
                    } else if quickActionManager.shouldOpenAddRom {
                        viewModel.isFilePickerPresented = true
                        quickActionManager.shouldOpenAddRom = false
                    }
                }
        }
        .defersSystemGestures(on: [])
        .persistentSystemOverlays(.automatic)
        .preferredColorScheme(colorScheme)
    }

    private func refreshSystemGesturePreferences() {
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    window.rootViewController?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                    window.rootViewController?.setNeedsUpdateOfHomeIndicatorAutoHidden()
                }
            }
        }
    }

    private var isTopBarScrolled: Bool {
        scrolledConsoles.contains(selectedConsole)
    }

    private func updateScrollState(for console: LibraryConsoleTab, offset: CGFloat) {
        let shouldShow = offset > 8
        let isCurrentlyShown = scrolledConsoles.contains(console)
        guard shouldShow != isCurrentlyShown else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if shouldShow {
                scrolledConsoles.insert(console)
            } else {
                scrolledConsoles.remove(console)
            }
        }
    }

    private func topScrollEdgeScrim(height: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask(
                    LinearGradient(
                        colors: [Color.black, Color.black.opacity(0.75), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            LinearGradient(
                colors: [
                    Color(UIColor.systemBackground).opacity(0.92),
                    Color(UIColor.systemBackground).opacity(0.55),
                    Color(UIColor.systemBackground).opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .shadow(color: Color.black.opacity(0.22), radius: 8, x: 0, y: 4)
        .opacity(isTopBarScrolled ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: isTopBarScrolled)
        .allowsHitTesting(false)
        .ignoresSafeArea(edges: .top)
    }

    private func launchGame(_ game: GameItem, initialSaveSlot: Int? = nil) {
        guard launchRequest == nil else { return }

        let needsSearchDismissal = isSearchExpanded || isSearchFocused || !viewModel.searchText.isEmpty
        if needsSearchDismissal {
            isSearchFocused = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            viewModel.searchText = ""
            isSearchExpanded = false

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                launchRequest = GameLaunchRequest(game: game, initialSaveSlot: initialSaveSlot)
            }
        } else {
            launchRequest = GameLaunchRequest(game: game, initialSaveSlot: initialSaveSlot)
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        Group {
            if viewModel.games.isEmpty {
                emptyState
            } else {
                GeometryReader { proxy in
                    let topInset = proxy.safeAreaInsets.top
                    let bottomInset = proxy.safeAreaInsets.bottom

                    TabView(selection: $selectedConsole) {
                        ForEach(availableConsoles) { console in
                            consolePage(for: console, topInset: topInset, bottomInset: bottomInset)
                                .tag(console)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .toolbar(.hidden, for: .tabBar)
                    .toolbar(.hidden, for: .bottomBar)
                    .animation(.spring(response: 0.32, dampingFraction: 0.85), value: selectedConsole)
                    .ignoresSafeArea(edges: [.top, .bottom])
                    .overlay(alignment: .top) {
                        topScrollEdgeScrim(height: topInset + 18)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        .overlay(alignment: .bottom) {
            floatingBottomBar
        }
    }

    // MARK: – Console Page
    private func games(for console: LibraryConsoleTab) -> [GameItem] {
        guard let filterName = console.consoleFilterName else {
            return viewModel.filteredGames
        }
        return viewModel.filteredGames.filter { $0.consoleName == filterName }
    }

    private func continuePlayingItems(for console: LibraryConsoleTab) -> [ContinuePlayingItem] {
        guard viewModel.searchText.isEmpty else { return [] }
        guard let filterName = console.consoleFilterName else {
            return saveStates
        }
        return saveStates.filter { $0.game.consoleName == filterName }
    }

    @ViewBuilder
    private func consolePage(for console: LibraryConsoleTab, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        let pageGames = games(for: console)
        let pageSaveStates = continuePlayingItems(for: console)

        if !viewModel.searchText.isEmpty && pageGames.isEmpty {
            noResultsState(topInset: topInset)
        } else if pageGames.isEmpty {
            emptyConsoleState(for: console)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if #unavailable(iOS 18.0) {
                        GeometryReader { geo in
                            Color.clear
                                .preference(
                                    key: LibraryScrollOffsetPreferenceKey.self,
                                    value: -geo.frame(in: .named("libraryScrollSpace")).minY
                                )
                        }
                        .frame(height: 0)
                    }

                    if !pageSaveStates.isEmpty {
                        continuePlayingSection(items: pageSaveStates)
                    }

                    if viewMode == "grid" {
                        gameGrid(games: pageGames)
                    } else {
                        gameList(games: pageGames)
                    }
                }
                .padding(.top, 60)
                .padding(.bottom, bottomInset + 72)
            }
            .modifier(LibraryScrollOffsetTrackerModifier { offset in
                updateScrollState(for: console, offset: offset)
            })
        }
    }

    // MARK: – Continue Playing Strip
    private func continuePlayingSection(items: [ContinuePlayingItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LocalizationHelper.string("library.continue_playing", default: "Continue Playing"))
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(items) { item in
                        Button {
                            launchGame(item.game, initialSaveSlot: item.slot)
                        } label: {
                            continuePlayingCard(for: item)
                        }
                        .buttonStyle(.plain)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .contextMenu {
                            Button {
                                launchGame(item.game, initialSaveSlot: item.slot)
                            } label: {
                                Label(NSLocalizedString("play", comment: ""), systemImage: "play.fill")
                            }

                            Button(role: .destructive) {
                                deleteSaveState(item)
                            } label: {
                                Label(LocalizationHelper.string("delete", default: "Delete"), systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .padding(.bottom, 6)
    }

    private func continuePlayingCard(for item: ContinuePlayingItem) -> some View {
        VStack(spacing: 0) {
            // Wide in-game screenshot preview
            ZStack {
                Color(UIColor.secondarySystemFill)

                if let thumbPath = item.thumbnailPath,
                   let thumbImage = UIImage(contentsOfFile: thumbPath) {
                    Image(uiImage: thumbImage)
                        .resizable()
                        .scaledToFill()
                } else if let coverImage = item.game.resolveCoverImage() {
                    Image(uiImage: coverImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 260, height: 138)
            .clipped()

            // Liquid Glass bottom info bar (no core name)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(saveSlotLabel(for: item))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)

                    Text(item.game.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)

                        Text(Self.relativeDateFormatter.localizedString(for: item.date, relativeTo: Date()))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Text(shortConsoleName(for: item.game.consoleName))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(consoleColor(for: item.game.consoleName))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(
                        consoleColor(for: item.game.consoleName).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(consoleColor(for: item.game.consoleName).opacity(0.35), lineWidth: 0.75)
                    )
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 260, alignment: .leading)
            .modifier(SaveCardLiquidGlassBarModifier())
        }
        .frame(width: 260)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 8, x: 0, y: 4)
    }

    private func saveSlotLabel(for item: ContinuePlayingItem) -> String {
        if item.slot == 0 {
            return LocalizationHelper.string("library.auto_save", default: "Auto Save")
        } else {
            return LocalizationHelper.format("saves.slot", Int64(item.slot))
        }
    }

    private func shortConsoleName(for consoleName: String) -> String {
        switch consoleName {
        case "SEGA Genesis":
            return "Genesis"
        case "SEGA Master System":
            return "Master System"
        case "SEGA CD":
            return "SEGA CD"
        case "SEGA 32X":
            return "32X"
        case "SEGA Game Gear":
            return "Game Gear"
        default:
            return consoleName
        }
    }

    private func deleteSaveState(_ item: ContinuePlayingItem) {
        let gameFileName = item.game.fileName
        let slot = item.slot
        let isYdCore = enableExperimentalCore

        withAnimation(.easeInOut(duration: 0.2)) {
            saveStates.removeAll { $0.id == item.id && $0.slot == item.slot }
        }

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let gameURL = URL(fileURLWithPath: gameFileName)
            let gameDir = gameURL.deletingLastPathComponent()
            let extensions = isYdCore
                ? ["_ydcore.state", "_ydcore.jpg", "_ydcore.png"]
                : [".state", ".jpg", ".png"]

            for ext in extensions {
                let fileURL = gameDir.appendingPathComponent("slot\(slot)\(ext)")
                try? fm.removeItem(at: fileURL)
            }

            if !isYdCore, let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
                let savesDir = docs.appendingPathComponent("Saves", isDirectory: true)
                let safeName = gameFileName.replacingOccurrences(of: "/", with: "_")
                for ext in extensions {
                    let fileURL = savesDir.appendingPathComponent("\(safeName)_slot\(slot)\(ext)")
                    try? fm.removeItem(at: fileURL)
                }
            }

            await MainActor.run {
                self.refreshSaveStates()
            }
        }
    }

    // MARK: – Floating Bottom Console & Search Bar
    private var activeDotColor: Color {
        Color.accentColor
    }

    private var inactiveDotColor: Color {
        Color.accentColor.opacity(0.32)
    }

    private func clearSearchText() {
        viewModel.searchText = ""
        isSearchFocused = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func closeSearch() {
        viewModel.searchText = ""
        isSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            isSearchExpanded = false
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private var floatingBottomBar: some View {
        HStack(spacing: 0) {
            if isSearchExpanded {
                HStack(spacing: 10) {
                    // Left: Liquid Glass Search Capsule
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.accentColor)

                        TextField(
                            LocalizationHelper.string("search", default: "Search..."),
                            text: $viewModel.searchText
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($isSearchFocused)
                        .onSubmit {
                            isSearchFocused = false
                        }

                        if !viewModel.searchText.isEmpty {
                            Button(action: clearSearchText) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    clearSearchText()
                                }
                            )
                            .accessibilityLabel(LocalizationHelper.string("clear", default: "Clear"))
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, viewModel.searchText.isEmpty ? 16 : 8)
                    .frame(height: 46)
                    .frame(maxWidth: .infinity)
                    .modifier(DockLiquidGlassCapsuleModifier(interactive: false))

                    // Right: Independent 46x46 Circular Liquid Glass Close Button
                    Button(action: closeSearch) {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(envColorScheme == .dark ? .white : .primary)
                            .frame(width: 46, height: 46)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modifier(DockLiquidGlassCircleModifier())
                    .highPriorityGesture(
                        TapGesture().onEnded {
                            closeSearch()
                        }
                    )
                    .accessibilityLabel(LocalizationHelper.string("close", default: "Close"))
                }
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.94, anchor: .trailing).combined(with: .opacity),
                    removal: .scale(scale: 0.94, anchor: .trailing).combined(with: .opacity)
                ))
            } else {
                // Leading: Circular Liquid Glass Grid/List view toggle button
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewMode = (viewMode == "grid") ? "list" : "grid"
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: viewMode == "grid" ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(DockLiquidGlassCircleModifier())
                .accessibilityLabel(viewMode == "grid" ? Text(NSLocalizedString("library.list_view", comment: "")) : Text(NSLocalizedString("library.grid_view", comment: "")))
                .transition(.scale(scale: 0.85).combined(with: .opacity))

                Spacer(minLength: 0)

                // Center: Compact Liquid Glass console capsule (house icon for All + dots for consoles)
                HStack(spacing: 8) {
                    ForEach(availableConsoles) { console in
                        let isSelected = (selectedConsole == console)
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                selectedConsole = console
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Group {
                                if console == .all {
                                    Image(systemName: "house.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(isSelected ? activeDotColor : inactiveDotColor)
                                        .scaleEffect(isSelected ? 1.15 : 1.0)
                                } else {
                                    Capsule()
                                        .fill(isSelected ? activeDotColor : inactiveDotColor)
                                        .frame(width: isSelected ? 16 : 6, height: 6)
                                }
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(console.title)
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.8), value: selectedConsole)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .modifier(DockLiquidGlassCapsuleModifier())
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

                Spacer(minLength: 0)

                // Trailing: Circular Liquid Glass search button
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        isSearchExpanded = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        isSearchFocused = true
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(DockLiquidGlassCircleModifier())
                .accessibilityLabel(LocalizationHelper.string("search", default: "Search..."))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // MARK: – Save State Scanner
    private func refreshSaveStates() {
        let snapshots: [(id: UUID, fileName: String)] = viewModel.games.map { ($0.id, $0.fileName) }
        let expectYdCore = enableExperimentalCore

        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            let legacySavesDir = docs?.appendingPathComponent("Saves", isDirectory: true)

            var discovered: [(gameID: UUID, slot: Int, date: Date, thumbnailPath: String?)] = []

            for snapshot in snapshots {
                let gameURL = URL(fileURLWithPath: snapshot.fileName)
                let gameDir = gameURL.deletingLastPathComponent()

                var latestSlot: Int?
                var latestDate: Date = .distantPast
                var latestIsLegacy = false

                if let files = try? fm.contentsOfDirectory(atPath: gameDir.path) {
                    for file in files {
                        guard file.hasPrefix("slot") else { continue }
                        let isYd = file.hasSuffix("_ydcore.state")
                        let isPico = file.hasSuffix(".state") && !isYd
                        guard (expectYdCore && isYd) || (!expectYdCore && isPico) else { continue }
                        let numStr = file
                            .replacingOccurrences(of: "slot", with: "")
                            .replacingOccurrences(of: "_ydcore.state", with: "")
                            .replacingOccurrences(of: ".state", with: "")
                        guard let slot = Int(numStr) else { continue }
                        let fullPath = gameDir.appendingPathComponent(file).path
                        if let attr = try? fm.attributesOfItem(atPath: fullPath),
                           let date = attr[.modificationDate] as? Date,
                           date > latestDate {
                            latestDate = date
                            latestSlot = slot
                            latestIsLegacy = false
                        }
                    }
                }

                if !expectYdCore, let savesDir = legacySavesDir {
                    let safeName = snapshot.fileName.replacingOccurrences(of: "/", with: "_")
                    if let files = try? fm.contentsOfDirectory(atPath: savesDir.path) {
                        for file in files {
                            guard file.hasPrefix("\(safeName)_slot"),
                                  file.hasSuffix(".state"),
                                  !file.hasSuffix("_ydcore.state") else { continue }
                            let numStr = file
                                .replacingOccurrences(of: "\(safeName)_slot", with: "")
                                .replacingOccurrences(of: ".state", with: "")
                            guard let slot = Int(numStr) else { continue }
                            let fullPath = savesDir.appendingPathComponent(file).path
                            if let attr = try? fm.attributesOfItem(atPath: fullPath),
                               let date = attr[.modificationDate] as? Date,
                               date > latestDate {
                                latestDate = date
                                latestSlot = slot
                                latestIsLegacy = true
                            }
                        }
                    }
                }

                if let slot = latestSlot {
                    var thumbPath: String?
                    let thumbCandidates: [URL]
                    if expectYdCore {
                        thumbCandidates = [
                            gameDir.appendingPathComponent("slot\(slot)_ydcore.jpg"),
                            gameDir.appendingPathComponent("slot\(slot)_ydcore.png")
                        ]
                    } else if latestIsLegacy, let savesDir = legacySavesDir {
                        let safeName = snapshot.fileName.replacingOccurrences(of: "/", with: "_")
                        thumbCandidates = [
                            savesDir.appendingPathComponent("\(safeName)_slot\(slot).jpg"),
                            savesDir.appendingPathComponent("\(safeName)_slot\(slot).png"),
                            gameDir.appendingPathComponent("slot\(slot).jpg"),
                            gameDir.appendingPathComponent("slot\(slot).png")
                        ]
                    } else {
                        thumbCandidates = [
                            gameDir.appendingPathComponent("slot\(slot).jpg"),
                            gameDir.appendingPathComponent("slot\(slot).png")
                        ]
                    }
                    for candidate in thumbCandidates where fm.fileExists(atPath: candidate.path) {
                        thumbPath = candidate.path
                        break
                    }

                    discovered.append((
                        gameID: snapshot.id,
                        slot: slot,
                        date: latestDate,
                        thumbnailPath: thumbPath
                    ))
                }
            }

            let sorted = discovered.sorted { $0.date > $1.date }
            await MainActor.run {
                let gamesById = Dictionary(uniqueKeysWithValues: viewModel.games.map { ($0.id, $0) })
                self.saveStates = sorted.compactMap { entry in
                    guard let game = gamesById[entry.gameID] else { return nil }
                    return ContinuePlayingItem(
                        game: game,
                        slot: entry.slot,
                        date: entry.date,
                        thumbnailPath: entry.thumbnailPath
                    )
                }
            }
        }
    }

    // MARK: – Empty State
    private var emptyState: some View {
        VStack(spacing: 24) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 8)

            Text(LocalizationHelper.string("library.empty.title", default: "No Games in Library"))
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)

            Text(NSLocalizedString("library.empty.subtitle", comment: ""))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                viewModel.isFilePickerPresented = true
            } label: {
                Label(LocalizationHelper.string("library.add_rom", default: "Add ROM"), systemImage: "plus.circle.fill")
                    .font(.headline)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(Color.accentColor)
            .padding(.top, 12)
        }
        .padding(32)
        .containerRelativeFrame(.vertical, alignment: .center)
    }

    // MARK: – Empty Console State
    private func emptyConsoleState(for console: LibraryConsoleTab) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tertiary)

            Text(LocalizationHelper.format("library.console.empty", console.title))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: – No Results State
    private func noResultsState(topInset: CGFloat) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 52))
                .foregroundStyle(.tertiary)

            Text(NSLocalizedString("no_results", comment: ""))
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Text(String(format: NSLocalizedString("no_results_for", comment: ""), viewModel.searchText))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .padding(.top, topInset + 56)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: – Game Grid
    private func gameGrid(games: [GameItem]) -> some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(games) { game in
                Button {
                    launchGame(game)
                } label: {
                    GameCardView(game: game)
                }
                .buttonStyle(.plain)
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contextMenu {
                    contextMenuContent(for: game)
                }
            }
        }
        .padding(16)
    }

    // MARK: – Game List
    private func gameList(games: [GameItem]) -> some View {
        LazyVStack(spacing: 10) {
            ForEach(games) { game in
                Button {
                    launchGame(game)
                } label: {
                    gameRow(for: game)
                }
                .buttonStyle(.plain)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contextMenu {
                    contextMenuContent(for: game)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func gameRow(for game: GameItem) -> some View {
        HStack(spacing: 14) {
            // Artwork / Cover thumbnail
            ZStack {
                if let uiImage = game.resolveCoverImage() {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipped()
                } else {
                    Color(UIColor.secondarySystemFill)
                    Image(systemName: "gamecontroller.fill")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Info
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(game.consoleName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(consoleColor(for: game.consoleName))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(consoleColor(for: game.consoleName).opacity(0.15))
                        .clipShape(Capsule())

                    if let year = game.releaseYear {
                        Text(year)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()

            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 6, x: 0, y: 3)
    }

    private func consoleColor(for name: String) -> Color {
        switch name {
        case "SEGA 32X":
            return Color(red: 255/255, green: 80/255, blue: 50/255)
        case "SEGA Master System":
            return Color(red: 170/255, green: 70/255, blue: 230/255)
        case "SEGA CD":
            return Color(red: 0/255, green: 200/255, blue: 215/255)
        case "SEGA Game Gear":
            return Color(red: 60/255, green: 200/255, blue: 120/255)
        default:
            return Color.blue
        }
    }

    // MARK: – Context Menu Content
    @ViewBuilder
    private func contextMenuContent(for game: GameItem) -> some View {
        Button {
            launchGame(game)
        } label: {
            Label(NSLocalizedString("play", comment: ""), systemImage: "play.fill")
        }

        Button {
            showingDetailsForGame = game
        } label: {
            Label(NSLocalizedString("library.game_info", comment: ""), systemImage: "info.circle")
        }
        
        Button {
            coverTarget = game
            showingCoverPicker = true
        } label: {
            Label(NSLocalizedString("change_cover", comment: ""), systemImage: "photo.on.rectangle")
        }

        Button {
            Task {
                await viewModel.fetchMetadata(for: game.id)
            }
        } label: {
            Label(NSLocalizedString("library.refresh_data", comment: ""), systemImage: "arrow.clockwise")
        }

        Button {
            renameTarget = game
            renameText = game.title
            showingRenameAlert = true
        } label: {
            Label(NSLocalizedString("library.rename", comment: ""), systemImage: "pencil")
        }

        Button {
            shareManager.share(game: game)
        } label: {
            Label(NSLocalizedString("share", comment: ""), systemImage: "square.and.arrow.up")
        }

        if game.coverImagePath != nil || game.resolveCoverImage() != nil {
            Button(role: .destructive) {
                viewModel.removeCoverImage(for: game)
            } label: {
                Label {
                    Text(NSLocalizedString("remove_artwork", comment: ""))
                } icon: {
                    Image(uiImage: Self.removeArtworkIcon)
                }
            }
        }

        Button(role: .destructive) {
            gameToDelete = game
            showingDeleteAlert = true
        } label: {
            Label(NSLocalizedString("library.delete", comment: ""), systemImage: "trash")
        }
    }
}

#Preview {
    GameLibraryView()
        .preferredColorScheme(.dark)
}
