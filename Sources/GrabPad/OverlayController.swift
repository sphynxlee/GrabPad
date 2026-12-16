import AppKit
import GrabPadCore

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class OverlayController: NSObject {
    let window: OverlayWindow
    let rootView = LaunchpadRootView()
    var onPersist: ((LayoutSnapshot) -> Void)?
    var onRescan: (() -> Void)?

    private(set) var phase: Phase = .hidden
    private var board: LayoutBoard
    private var apps: [String: ScannedApp] = [:]
    private var iconCache: [String: NSImage] = [:]
    private let wallpapers = WallpaperCache()
    private let driver = RevealDriver()
    private var rootPage = 0
    private var rootPageSize = GrabPadCopy.canonicalPageSize
    private var pendingAnchor: Int?
    private var folderID: String?
    private var folderPage = 0
    private var searchText = ""
    private var searchPage = 0
    private var resume: Resume?
    private var focusIndex: Int?
    private var keyboardNav = false
    private var pendingRename: String?
    private var previousApp: NSRunningApplication?
    private var router = InputRouter()

    enum Phase { case hidden, previewing, open, closing }

    var isCommittedOpen: Bool { phase == .open }

    init(board: LayoutBoard) {
        self.board = board
        self.pendingAnchor = board.snapshot.lastPageIndex * GrabPadCopy.canonicalPageSize
        window = OverlayWindow(
            contentRect: NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1280, height: 800),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isMovable = false
        window.isReleasedWhenClosed = false
        // Above the menu bar so the launcher covers it. The window frame stops
        // short of the Dock, so the real Dock stays visible and clickable.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        window.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .stationary]
        window.contentView = rootView
        window.ignoresMouseEvents = true
        rootView.onAction = { [weak self] action in self?.perform(action) }
        rootView.imageForRef = { [weak self] ref in self?.icon(for: ref) }
        driver.onChange = { [weak self] progress in
            guard let self else { return }
            let motion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let transparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            self.rootView.applyReveal(progress: progress, reduceMotion: motion, reduceTransparency: transparency)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
    }

    func setCatalog(_ scanned: [ScannedApp]) {
        apps = Dictionary(scanned.map { ($0.ref, $0) }, uniquingKeysWith: { current, _ in current })
        iconCache.removeAll()
        if phase != .hidden { rebuild() }
    }

    func applyCatalog(_ scanned: [ScannedApp]) {
        apps = Dictionary(scanned.map { ($0.ref, $0) }, uniquingKeysWith: { current, _ in current })
        board.reconcile(present: Set(scanned.map(\.ref)), newcomers: scanned.map(\.ref))
        iconCache.removeAll()
        persistNow()
        if phase != .hidden { rebuild() }
    }

    func resetLayout() {
        let refs = apps.values.sorted {
            $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending
        }.map(\.ref)
        board = LayoutBoard.fresh(appRefs: refs)
        rootPage = 0
        folderID = nil
        folderPage = 0
        searchText = ""
        searchPage = 0
        resume = nil
        focusIndex = nil
        rootView.setSearchTextQuiet("")
        persistNow()
        if phase != .hidden { rebuild() }
    }

    func open() {
        guard phase != .open else { return }
        rememberFront()
        phase = .open
        placeWindow()
        window.ignoresMouseEvents = false
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        rebuild()
        rootView.focusSearch()
        loadWallpaper()
        driver.animate(to: 1, duration: 0.20, completion: nil)
        scheduleSnapshotIfRequested()
    }

    func close(restorePrevious: Bool) {
        guard phase != .hidden else { return }
        rootView.cancelInteraction()
        phase = .closing
        let restore = restorePrevious
        driver.animate(to: 0, duration: 0.16) { [weak self] in
            guard let self, self.phase == .closing else { return }
            self.finishHide(restorePrevious: restore)
        }
    }

    func toggle() {
        syncRouter()
        switch router.toggle() {
        case .show: open()
        case .hide: close(restorePrevious: true)
        default: break
        }
    }

    func preview(progress: CGFloat) {
        guard phase != .closing else { return }
        if phase == .hidden {
            phase = .previewing
            placeWindow()
            window.ignoresMouseEvents = true
            window.orderFrontRegardless()
            rebuild()
            loadWallpaper()
        }
        driver.set(progress)
    }

    func cancelPreview() {
        if phase == .open {
            driver.animate(to: 1, duration: 0.16, completion: nil)
        } else if phase == .previewing {
            phase = .closing
            driver.animate(to: 0, duration: 0.16) { [weak self] in
                guard let self, self.phase == .closing else { return }
                self.finishHide(restorePrevious: false)
            }
        }
    }

    func shutdown() {
        rootView.cancelInteraction()
        finishHide(restorePrevious: false)
        driver.set(0)
    }

    private func scheduleSnapshotIfRequested() {
        guard ProcessInfo.processInfo.environment["GRABPAD_SNAPSHOT"] != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            self.writeSnapshotIfRequested()
        }
    }

    private func writeSnapshotIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["GRABPAD_SNAPSHOT"], !path.isEmpty else { return }
        rootView.layoutSubtreeIfNeeded()
        let bounds = rootView.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = rootView.bitmapImageRepForCachingDisplay(in: bounds)
        else { return }
        rootView.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        fputs("snapshot apps=\(apps.count) bytes=\(data.count)\n", stderr)
    }

    private func finishHide(restorePrevious: Bool) {
        let restore = restorePrevious && phase != .hidden
        window.orderOut(nil)
        window.ignoresMouseEvents = true
        guard phase != .hidden else { return }
        phase = .hidden
        searchText = ""
        folderID = nil
        resume = nil
        focusIndex = nil
        keyboardNav = false
        rootView.setSearchTextQuiet("")
        driver.set(0)
        syncPageIndex()
        persistNow()
        if restore {
            previousApp?.activate(options: [.activateAllWindows])
        }
    }

    private func perform(_ action: LaunchpadAction) {
        switch action {
        case .background:
            syncRouter()
            if router.close() == .hide { close(restorePrevious: true) }
        case .outsideFolder:
            syncRouter()
            if router.clickOutsideFolder() == .closeFolder {
                folderID = nil
                folderPage = 0
                focusIndex = nil
                rebuild()
            }
        case .activate(let ref):
            launch(ref)
        case .openFolder(let id):
            guard board.snapshot.folders[id] != nil else { return }
            folderID = id
            folderPage = 0
            focusIndex = nil
            keyboardNav = false
            rebuild()
        case .selectPage(let page):
            setActivePage(page)
        case .stepPage(let delta):
            let count = Paging.pageCount(itemCount: activeRefs().count, pageSize: activePageSize())
            setActivePage(min(max(0, activePage() + delta), count - 1))
        case .searchChanged(let text):
            updateSearch(text)
        case .place(let ref, let folder, let index):
            let removed = board.place(ref, inFolder: folder, at: index).removedFolderIDs
            if let folderID, removed.contains(folderID) { self.folderID = nil }
            persistSoon()
            rebuild()
        case .merge(let dragged, let onto):
            let result = board.merge(draggedApp: dragged, ontoApp: onto)
            if let id = result.createdFolderID {
                folderID = id
                folderPage = 0
                pendingRename = id
            }
            persistSoon()
            rebuild()
        case .addToFolder(let ref, let folder):
            _ = board.addApp(ref, toFolder: folder)
            persistSoon()
            rebuild()
        case .rename(let id, let name):
            let saved = board.renameFolder(id: id, to: name)
            if board.snapshot.folders[id]?.name == saved {
                persistSoon()
            }
            rebuild()
        case .escape:
            handleEscape()
        case .moveFocus(let direction):
            moveFocus(direction)
        case .launchFocused:
            launchFocused()
        }
    }

    private func handleEscape() {
        syncRouter()
        switch router.escape() {
        case .hide:
            close(restorePrevious: true)
        case .clearSearch:
            rootView.setSearchTextQuiet("")
            updateSearch("")
        case .closeFolder:
            folderID = nil
            focusIndex = nil
            rebuild()
        case .cancelDrag, .cancelRename:
            rootView.cancelInteraction()
            rebuild()
        case .ignored, .show:
            break
        }
    }

    private func updateSearch(_ text: String) {
        let wasSearching = !searchText.isEmpty
        let nowSearching = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if nowSearching && !wasSearching {
            resume = Resume(folderID: folderID, rootPage: rootPage, folderPage: folderPage)
            folderID = nil
            searchPage = 0
            focusIndex = 0
            keyboardNav = true
        } else if !nowSearching && wasSearching {
            if let resume {
                folderID = resume.folderID
                rootPage = resume.rootPage
                folderPage = resume.folderPage
                self.resume = nil
            }
            focusIndex = nil
            keyboardNav = false
        }
        searchText = text
        if nowSearching { focusIndex = 0 }
        rebuild()
    }

    private func moveFocus(_ direction: FocusMove) {
        let refs = activeRefs()
        let pageSize = activePageSize()
        let page = activePage()
        let start = page * pageSize
        let count = min(pageSize, max(0, refs.count - start))
        let local = focusIndex.flatMap { index -> Int? in
            guard index >= start, index < start + count else { return nil }
            return index - start
        }
        let moved = GridFocus.move(from: local, itemCount: count, columns: activeColumns(), direction: direction)
        focusIndex = start + moved
        keyboardNav = true
        rebuild()
    }

    private func launchFocused() {
        guard let focusIndex else { return }
        let refs = activeRefs()
        guard refs.indices.contains(focusIndex) else { return }
        let ref = refs[focusIndex]
        if let id = LayoutBoard.folderID(ref) {
            folderID = id
            folderPage = 0
            self.focusIndex = nil
            rebuild()
        } else if !searchText.isEmpty || keyboardNav {
            launch(ref)
        }
    }

    private func launch(_ ref: String) {
        guard ref.hasPrefix("app:"), let app = apps[ref] else { return }
        phase = .closing
        rootView.cancelInteraction()
        let url = URL(fileURLWithPath: app.path)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] running, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if running != nil {
                    self.finishHide(restorePrevious: false)
                } else {
                    self.phase = .open
                    self.window.ignoresMouseEvents = false
                    self.window.makeKeyAndOrderFront(nil)
                    self.driver.animate(to: 1, duration: 0.12, completion: nil)
                    self.showOpenFailure()
                }
            }
        }
        driver.animate(to: 0, duration: 0.16, completion: nil)
    }

    private func showOpenFailure() {
        let alert = NSAlert()
        alert.messageText = Copy.cannotOpen
        alert.informativeText = Copy.cannotOpenDetail
        alert.addButton(withTitle: Copy.rescan)
        alert.addButton(withTitle: Copy.cancel)
        if alert.runModal() == .alertFirstButtonReturn {
            onRescan?()
        }
    }

    private func setActivePage(_ page: Int) {
        let count = Paging.pageCount(itemCount: activeRefs().count, pageSize: activePageSize())
        let clamped = min(max(0, page), max(0, count - 1))
        if folderID != nil && searchText.isEmpty {
            folderPage = clamped
        } else if !searchText.isEmpty {
            searchPage = clamped
        } else {
            rootPage = clamped
            syncPageIndex()
            persistSoon()
        }
        focusIndex = nil
        rebuild()
    }

    private func rebuild() {
        let metrics = currentMetrics()
        if metrics.pageSize != rootPageSize {
            let anchor = rootPage * rootPageSize
            rootPageSize = metrics.pageSize
            rootPage = anchor / max(metrics.pageSize, 1)
        }
        if let anchor = pendingAnchor {
            pendingAnchor = nil
            rootPage = anchor / max(metrics.pageSize, 1)
        }
        let searching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let rootRefs: [String]
        if searching {
            rootRefs = AppSearch.results(query: searchText, apps: searchables()).map(\.ref)
        } else {
            rootRefs = board.snapshot.root
        }
        rootPage = Paging.clamped(page: rootPage, itemCount: rootRefs.count, pageSize: metrics.pageSize)
        var folderItems: [PageItem]?
        var folderTitle: String?
        if let folderID, !searching, let folder = board.snapshot.folders[folderID] {
            let pageSize = 15
            folderPage = Paging.clamped(page: folderPage, itemCount: folder.items.count, pageSize: pageSize)
            folderItems = makeItems(folder.items)
            folderTitle = folder.name
        } else if folderID != nil && searching {
            folderItems = nil
        }
        let rootItems = makeItems(rootRefs)
        let activeCount = folderItems?.count ?? rootItems.count
        if let focusIndex, focusIndex >= activeCount { self.focusIndex = activeCount > 0 ? 0 : nil }
        let empty: String?
        if searching && rootItems.isEmpty {
            empty = Copy.noResults
        } else if !searching && folderItems == nil && rootItems.isEmpty {
            empty = Copy.noApps
        } else {
            empty = nil
        }
        rootView.apply(model: LaunchpadModel(
            rootItems: rootItems,
            rootPage: searching ? searchPage : rootPage,
            rootColumns: metrics.columns,
            rootRows: metrics.rows,
            folderItems: folderItems,
            folderPage: folderPage,
            folderID: searching ? nil : folderID,
            folderTitle: folderTitle,
            searchText: searchText,
            isSearching: searching,
            emptyMessage: empty,
            focusIndex: focusIndex,
            showFocusRing: keyboardNav || (searching && focusIndex != nil),
            dragEnabled: !searching
        ))
        if pendingRename != nil {
            self.pendingRename = nil
            rootView.beginRename()
        }
    }

    private func makeItems(_ refs: [String]) -> [PageItem] {
        let items = refs.compactMap(pageItem(for:))
        let counts = Dictionary(grouping: items, by: \.title).mapValues(\.count)
        return items.map { item in
            var copy = item
            if !item.isFolder, let count = counts[item.title], count > 1, let path = apps[item.ref]?.path {
                copy.tip = path
            }
            return copy
        }
    }

    private func pageItem(for ref: String) -> PageItem? {
        if let id = LayoutBoard.folderID(ref), let folder = board.snapshot.folders[id] {
            return PageItem(
                ref: ref,
                title: folder.name,
                isFolder: true,
                tip: nil,
                accessibility: Copy.folderAccessibility(name: folder.name, count: folder.items.count),
                previewRefs: Array(folder.items.prefix(9))
            )
        }
        guard let app = apps[ref] else { return nil }
        return PageItem(
            ref: ref,
            title: app.localizedName,
            isFolder: false,
            tip: nil,
            accessibility: Copy.appAccessibility(name: app.localizedName),
            previewRefs: []
        )
    }

    private func searchables() -> [SearchableApp] {
        board.appRefsInTraversalOrder().compactMap { ref in
            guard let app = apps[ref] else { return nil }
            return SearchableApp(
                ref: ref,
                localizedName: app.localizedName,
                bundleName: app.bundleName,
                fileName: app.fileName,
                path: app.path
            )
        }
    }

    private func activeRefs() -> [String] {
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AppSearch.results(query: searchText, apps: searchables()).map(\.ref)
        }
        if let folderID, let folder = board.snapshot.folders[folderID] {
            return folder.items
        }
        return board.snapshot.root
    }

    private func activePage() -> Int {
        if !searchText.isEmpty { return searchPage }
        if folderID != nil { return folderPage }
        return rootPage
    }

    private func activePageSize() -> Int {
        if folderID != nil && searchText.isEmpty { return 15 }
        return max(1, currentMetrics().pageSize)
    }

    private func activeColumns() -> Int {
        if folderID != nil && searchText.isEmpty { return 5 }
        return max(1, currentMetrics().columns)
    }

    private func currentMetrics() -> GridMetrics {
        GridMetrics.compute(contentSize: contentSize())
    }

    private func contentSize() -> CGSize {
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return CGSize(width: 1440, height: 900) }
        let safe = screen.safeAreaInsets
        let windowFrame = window.frame.width > 1 ? window.frame : screen.frame
        let flipped = rootView.bounds.height > 1 ? rootView.bounds.height : windowFrame.height
        let rect = ScreenLayout.contentRect(
            screen: ScreenMetrics(
                frame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeArea: Insets(top: safe.top, left: safe.left, bottom: safe.bottom, right: safe.right)
            ),
            windowFrame: windowFrame,
            flippedHeight: flipped
        )
        return rect.size
    }

    private func placeWindow() {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(location) } ?? window.screen ?? NSScreen.main
        guard let screen else { return }
        window.setFrame(Self.launcherFrame(for: screen), display: true)
    }

    /// Full screen, including the menu bar, with the Dock's strip removed.
    static func launcherFrame(for screen: NSScreen) -> CGRect {
        let frame = screen.frame
        let visible = screen.visibleFrame
        var rect = frame
        if visible.minX > frame.minX + 1 {
            let dock = visible.minX - frame.minX
            rect.origin.x += dock
            rect.size.width -= dock
        } else if frame.maxX > visible.maxX + 1 {
            rect.size.width -= frame.maxX - visible.maxX
        }
        if visible.minY > frame.minY + 1 {
            let dock = visible.minY - frame.minY
            rect.origin.y += dock
            rect.size.height -= dock
        }
        return rect.integral
    }

    private func loadWallpaper() {
        guard let screen = window.screen else { return }
        wallpapers.request(screen: screen) { [weak self] image in
            self?.rootView.setWallpaper(image)
        }
    }

    private func rememberFront() {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = app
        }
    }

    private func syncRouter() {
        router.isShown = phase == .open
        router.hasFolder = folderID != nil && searchText.isEmpty
        router.isSearching = !searchText.isEmpty
        router.isDragging = rootView.isDragging
        router.isRenaming = rootView.isRenaming
        router.isComposing = rootView.isComposing
    }

    private func syncPageIndex() {
        let anchor = rootPage * max(rootPageSize, 1)
        board.snapshot.lastPageIndex = anchor / GrabPadCopy.canonicalPageSize
    }

    private func persistSoon() {
        syncPageIndex()
        persistNow()
    }

    private func persistNow() {
        syncPageIndex()
        onPersist?(board.snapshot)
    }

    private func icon(for ref: String) -> NSImage? {
        if let cached = iconCache[ref] { return cached }
        guard let path = apps[ref]?.path else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        iconCache[ref] = image
        return image
    }

    @objc private func screensChanged() {
        rootView.cancelInteraction()
        guard phase == .open || phase == .previewing else { return }
        let screen = window.screen
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        if let screen {
            window.setFrame(Self.launcherFrame(for: screen), display: true)
        }
        loadWallpaper()
        rebuild()
    }

    @objc private func appActivated(_ notification: Notification) {
        guard phase == .open else { return }
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return }
        if app == previousApp && NSApp.isActive { return }
        close(restorePrevious: false)
    }
}

private struct Resume {
    var folderID: String?
    var rootPage: Int
    var folderPage: Int
}

@MainActor
private final class RevealDriver {
    var progress: CGFloat = 0
    var onChange: ((CGFloat) -> Void)?
    private let clock = FrameClock()

    func set(_ value: CGFloat) {
        clock.stop()
        progress = value
        onChange?(value)
    }

    func animate(to target: CGFloat, duration: TimeInterval, completion: (() -> Void)?) {
        clock.stop()
        let start = progress
        let began = CACurrentMediaTime()
        clock.onFrame = { [weak self] in
            guard let self else { return }
            let u = min(1, (CACurrentMediaTime() - began) / max(duration, 0.01))
            self.progress = start + (target - start) * Motion.easeOut(u)
            self.onChange?(self.progress)
            if u >= 1 {
                self.clock.stop()
                completion?()
            }
        }
        clock.start()
    }
}
