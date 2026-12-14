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

private struct LibraryConsoleScrollPage<Content: View>: View {
    let fadeColor: Color
    @ViewBuilder let content: () -> Content
    @State private var bottomProgress: Double = 0

    var body: some View {
        ScrollView {
            content()
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .onScrollGeometryChange(for: Double.self) { geo in
            let remainingBottom = max(0, geo.contentSize.height - geo.visibleRect.maxY)
            let isScrollable = geo.contentSize.height > geo.visibleRect.height + 4
            let progress = isScrollable ? min(max(remainingBottom / 24.0, 0), 1) : 0
            return (progress * 20).rounded() / 20
        } action: { _, newValue in
            bottomProgress = newValue
        }
        .overlay(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: fadeColor.opacity(0.0), location: 0.0),
                    .init(color: fadeColor.opacity(0.55), location: 0.55),
                    .init(color: fadeColor.opacity(0.95), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 92)
            .opacity(bottomProgress)
            .animation(.easeOut(duration: 0.12), value: bottomProgress)
            .allowsHitTesting(false)
        }
    }
}

struct GameLibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var envColorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @StateObject private var viewModel = GameLibraryViewModel()
    @ObservedObject private var quickActionManager = QuickActionManager.shared

    @AppStorage("appTheme") private var appTheme = "system"
    @AppStorage("libraryViewMode") private var viewMode = "grid" // "grid" or "list"
    @AppStorage("lastPlayedFileName") private var lastPlayedFileName = ""
    @AppStorage(CoreSettings.enableExperimentalKey) private var enableExperimentalCore = false

    @State private var selectedConsole: LibraryConsoleTab = .all
    @State private var isScrubbingPages = false
    @State private var pageCapsuleWidth: CGFloat = 0
    @State private var horizontalDragOffset: CGFloat = 0
    @State private var pageDragAxisLocked: Bool? = nil
    @State private var isSearchExpanded = false
    @State private var topChromeHeight: CGFloat = 100
    @FocusState private var isSearchFocused: Bool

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

    private var selectedConsoleIndex: Int {
        availableConsoles.firstIndex(of: selectedConsole) ?? 0
    }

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
                .toolbar(.hidden, for: .navigationBar)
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
                .fullScreenCover(item: $launchRequest, onDismiss: {
                    SystemHomeBarManager.shared.setEmulatorActive(false)
                }) { request in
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
                        SystemHomeBarManager.shared.setEmulatorActive(true)
                    } else {
                        refreshSystemGesturePreferences()
                    }
                }
                .onChange(of: enableExperimentalCore) { _, isEnabled in
                    if !isEnabled && selectedConsole == .segaCD {
                        selectedConsole = .all
                    }
                }
                .onChange(of: isSearchExpanded) { _, expanded in
                    horizontalDragOffset = 0
                    pageDragAxisLocked = nil
                    if !expanded {
                        if !viewModel.searchText.isEmpty {
                            viewModel.searchText = ""
                        }
                        if isSearchFocused {
                            isSearchFocused = false
                        }
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        viewModel.syncWithDocumentsDirectory()
                        quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
                        refreshSystemGesturePreferences()
                    } else {
                        horizontalDragOffset = 0
                        pageDragAxisLocked = nil
                    }
                }
                .onAppear {
                    viewModel.syncWithDocumentsDirectory()
                    quickActionManager.updateShortcuts(games: viewModel.games, lastPlayedFileName: lastPlayedFileName)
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
        SystemHomeBarManager.shared.setEmulatorActive(launchRequest != nil)
    }

    private var isLandscape: Bool {
        verticalSizeClass == .compact
    }

    private var isSearching: Bool {
        isSearchExpanded || !viewModel.searchText.isEmpty
    }

    private var topFadeColor: Color {
        envColorScheme == .dark ? .black : .white
    }

    private var topHeaderBar: some View {
        ZStack {
            Text(selectedConsole.title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 64)

            HStack {
                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(NSLocalizedString("settings", comment: ""))

                Spacer(minLength: 0)

                Button {
                    viewModel.isFilePickerPresented = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(Text(NSLocalizedString("library.add_rom", comment: "")))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, isLandscape ? 14 : 4)
        .padding(.bottom, 4)
        .opacity(isSearching ? 0 : 1)
        .allowsHitTesting(!isSearching)
        .animation(.easeInOut(duration: 0.2), value: isSearching)
        .shadow(color: Color.black.opacity(envColorScheme == .dark ? 0.28 : 0.1), radius: 8, x: 0, y: 3)
        .background {
            LinearGradient(
                stops: [
                    .init(color: topFadeColor.opacity(0.95), location: 0),
                    .init(color: topFadeColor.opacity(0.75), location: 0.6),
                    .init(color: Color.clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .padding(.bottom, -32)
            .ignoresSafeArea(.container, edges: .top)
            .allowsHitTesting(false)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height + proxy.safeAreaInsets.top
        } action: { newValue in
            topChromeHeight = newValue
        }
        .zIndex(1)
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
        ZStack(alignment: .top) {
            if viewModel.games.isEmpty {
                emptyState
                    .padding(.top, topChromeHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let pageWidth = geometry.size.width
                    let pageHeight = geometry.size.height
                    let selectedIndex = selectedConsoleIndex

                    HStack(spacing: 0) {
                        ForEach(availableConsoles) { console in
                            consolePage(for: console, applyingSearch: isSearching && console == selectedConsole)
                                .frame(width: pageWidth, height: pageHeight)
                                .clipped()
                        }
                    }
                    .offset(x: -CGFloat(selectedIndex) * pageWidth + horizontalDragOffset)
                    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selectedConsole)
                    .frame(width: pageWidth, height: pageHeight, alignment: .leading)
                    .clipped()
                    .contentShape(Rectangle())
                    .simultaneousGesture(
                        horizontalPageSwipeGesture(pageWidth: pageWidth),
                        isEnabled: !isSearching
                    )
                }
                .ignoresSafeArea(.container, edges: [.top, .bottom])
            }

            topHeaderBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        .overlay(alignment: .bottom) {
            floatingBottomBar
                .background(alignment: .bottom) {
                    if isSearching {
                        LinearGradient(
                            stops: [
                                .init(color: Color.clear, location: 0),
                                .init(color: Color(UIColor.systemGroupedBackground).opacity(0.7), location: 0.5),
                                .init(color: Color(UIColor.systemGroupedBackground).opacity(0.7), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
        }
    }

    private func horizontalPageSwipeGesture(pageWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { value in
                guard !isSearching, pageWidth > 0 else { return }

                let dx = value.translation.width
                let dy = value.translation.height

                if pageDragAxisLocked == nil {
                    if abs(dx) > abs(dy) && abs(dx) > 12 {
                        pageDragAxisLocked = true
                    } else if abs(dy) >= abs(dx) {
                        pageDragAxisLocked = false
                        return
                    } else {
                        return
                    }
                }

                guard pageDragAxisLocked == true else { return }

                let currentIndex = selectedConsoleIndex
                let lastIndex = max(availableConsoles.count - 1, 0)
                let isOverscrollingLeading = (currentIndex == 0 && dx > 0)
                let isOverscrollingTrailing = (currentIndex == lastIndex && dx < 0)
                horizontalDragOffset = (isOverscrollingLeading || isOverscrollingTrailing) ? dx * 0.25 : dx
            }
            .onEnded { value in
                let wasHorizontal = (pageDragAxisLocked == true)
                pageDragAxisLocked = nil

                guard wasHorizontal, !isSearching, pageWidth > 0 else {
                    if horizontalDragOffset != 0 {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            horizontalDragOffset = 0
                        }
                    }
                    return
                }

                let currentIndex = selectedConsoleIndex
                let totalPages = availableConsoles.count
                let translation = value.translation.width
                let predicted = value.predictedEndTranslation.width
                let distanceThreshold = pageWidth * 0.22
                let flickThreshold = pageWidth * 0.35

                var targetIndex = currentIndex
                if (translation < -distanceThreshold || predicted < -flickThreshold) && currentIndex < totalPages - 1 {
                    targetIndex = currentIndex + 1
                } else if (translation > distanceThreshold || predicted > flickThreshold) && currentIndex > 0 {
                    targetIndex = currentIndex - 1
                }

                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    horizontalDragOffset = 0
                    if totalPages > 0 {
                        selectedConsole = availableConsoles[targetIndex]
                    }
                }
            }
    }

    // MARK: – Console Page
    private func games(for console: LibraryConsoleTab, applyingSearch: Bool = true) -> [GameItem] {
        let baseGames: [GameItem]
        if applyingSearch {
            baseGames = viewModel.filteredGames
        } else {
            var seen = Set<String>()
            baseGames = viewModel.games.filter { game in
                let can = URL(fileURLWithPath: game.fileName).resolvingSymlinksInPath().path
                return seen.insert(can).inserted
            }
        }
        guard let filterName = console.consoleFilterName else {
            return baseGames
        }
        return baseGames.filter { $0.consoleName == filterName }
    }

    @ViewBuilder
    private func consolePage(for console: LibraryConsoleTab, applyingSearch: Bool = true) -> some View {
        let pageGames = games(for: console, applyingSearch: applyingSearch)

        if applyingSearch && !viewModel.searchText.isEmpty && pageGames.isEmpty {
            noResultsState
                .padding(.top, topChromeHeight)
        } else if pageGames.isEmpty {
            emptyConsoleState(for: console)
                .padding(.top, topChromeHeight)
        } else {
            LibraryConsoleScrollPage(fadeColor: envColorScheme == .dark ? .black : Color(UIColor.systemGroupedBackground)) {
                VStack(alignment: .leading, spacing: 0) {
                    if viewMode == "grid" {
                        gameGrid(games: pageGames)
                    } else {
                        gameList(games: pageGames)
                    }
                }
                .padding(.top, topChromeHeight + (isLandscape ? 24 : 32))
                .padding(.bottom, 112)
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
                GlassEffectContainer(spacing: 8) {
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
                        .frame(height: 44)
                        .frame(maxWidth: .infinity)
                        .modifier(DockLiquidGlassCapsuleModifier(interactive: false))

                        // Right: Independent 44x44 Circular Liquid Glass Close Button
                        Button(action: closeSearch) {
                            Image(systemName: "xmark")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(envColorScheme == .dark ? .white : .primary)
                                .frame(width: 44, height: 44)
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
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(viewMode == "grid" ? Text(NSLocalizedString("library.list_view", comment: "")) : Text(NSLocalizedString("library.grid_view", comment: "")))
                .transition(.scale(scale: 0.85).combined(with: .opacity))

                Spacer(minLength: 0)

                // Center: Compact Liquid Glass console capsule (house icon for All + dots for consoles)
                HStack(spacing: 8) {
                    ForEach(availableConsoles) { console in
                        let isSelected = (selectedConsole == console)
                        Button {
                            pageDragAxisLocked = nil
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                horizontalDragOffset = 0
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
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selectedConsole)
                .padding(.horizontal, 18)
                .frame(height: 46)
                .contentShape(Capsule())
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    pageCapsuleWidth = newWidth
                }
                .modifier(DockLiquidGlassCapsuleModifier())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !isSearching else { return }
                            pageDragAxisLocked = nil
                            if !isScrubbingPages {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                    isScrubbingPages = true
                                }
                            }
                            let totalPages = availableConsoles.count
                            guard totalPages > 0, pageCapsuleWidth > 0 else { return }
                            let progress = min(max(value.location.x / pageCapsuleWidth, 0), 0.9999)
                            let targetIndex = min(max(Int(progress * Double(totalPages)), 0), totalPages - 1)
                            let targetConsole = availableConsoles[targetIndex]
                            let consoleChanged = (targetConsole != selectedConsole)
                            if consoleChanged || horizontalDragOffset != 0 {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    horizontalDragOffset = 0
                                    selectedConsole = targetConsole
                                }
                                if consoleChanged {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                }
                            }
                        }
                        .onEnded { _ in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                isScrubbingPages = false
                            }
                        }
                )
                .scaleEffect(isScrubbingPages ? 1.06 : 1.0)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))

                Spacer(minLength: 0)

                // Trailing: Circular Liquid Glass search button
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        isSearchExpanded = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if isSearchExpanded {
                            isSearchFocused = true
                        }
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: Circle())
                .accessibilityLabel(LocalizationHelper.string("search", default: "Search..."))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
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
    private var noResultsState: some View {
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
        .padding(.top, 48)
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
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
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
        .padding(.bottom, 12)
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
