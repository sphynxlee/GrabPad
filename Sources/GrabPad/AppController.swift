import AppKit
import Carbon
import Darwin
import GrabPadCore
import ServiceManagement
import SwiftUI

extension Notification.Name {
    static let grabpadShow = Notification.Name("com.kaiton.GrabPad.show")
}

// `flock` the function collides with `struct flock` in the Darwin overlay.
@_silgen_name("flock")
private func grabpadFlock(_ fd: Int32, _ operation: Int32) -> Int32

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let supportURL: URL
    private let store: LayoutStore
    private var overlay: OverlayController?
    private let hotkey = HotkeyCenter()
    private let multitouch = MultitouchMonitor()
    private let watcher = DirectoryWatcher()
    private let settingsModel = SettingsModel()
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var instanceFD: Int32 = -1
    private var tracker = GestureTracker()
    private var gestureEnabled = true
    private var gestureAvailable = true
    private var pinchCount = 0
    private var spreadCount = 0
    private var scanning = false
    private var scanAgain = false
    private var recordMonitor: Any?
    private var board = LayoutBoard.fresh(appRefs: [])

    override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        supportURL = base.appendingPathComponent("GrabPad", isDirectory: true)
        store = LayoutStore(directory: supportURL)
        super.init()
    }

    func acquireInstance() -> Bool {
        try? FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true)
        let path = supportURL.appendingPathComponent("instance.lock").path
        let fd = Darwin.open(path, Darwin.O_CREAT | Darwin.O_RDWR, 0o644)
        if fd < 0 { return true }
        if grabpadFlock(fd, Darwin.LOCK_EX | Darwin.LOCK_NB) != 0 {
            Darwin.close(fd)
            return false
        }
        instanceFD = fd
        return true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        loadLayout()
        let overlay = OverlayController(board: board)
        overlay.onPersist = { [weak self] snapshot in
            try? self?.store.save(snapshot)
            self?.board.snapshot = snapshot
        }
        overlay.onRescan = { [weak self] in self?.scan() }
        self.overlay = overlay
        if !CatalogCache.load(from: supportURL).isEmpty {
            overlay.setCatalog(CatalogCache.load(from: supportURL))
        }
        buildMenu()
        hotkey.onPress = { [weak self] in self?.overlay?.toggle() }
        hotkey.install()
        settingsModel.shortcutLabel = hotkey.label
        if hotkey.registrationFailed {
            DispatchQueue.main.async { self.warnHotkey() }
        }
        gestureEnabled = UserDefaults.standard.object(forKey: "gestureEnabled") as? Bool ?? true
        settingsModel.gestureEnabled = gestureEnabled
        settingsModel.loginEnabled = SMAppService.mainApp.status == .enabled
        multitouch.onTouches = { [weak self] touches, time in
            self?.handleTouches(touches, time: time)
        }
        multitouch.onFailure = { [weak self] _ in
            self?.gestureAvailable = false
            self?.refreshGestureStatus()
        }
        if gestureEnabled { multitouch.start() }
        refreshGestureStatus()
        watcher.onChange = { [weak self] in self?.scan() }
        watcher.start(paths: scanRoots().map(\.path))
        DistributedNotificationCenter.default().addObserver(
            forName: .grabpadShow,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.overlay?.open() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(wake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        scan()
        appendLog("startup os=\(ProcessInfo.processInfo.operatingSystemVersionString) channel=multitouch permission=none")
        if ProcessInfo.processInfo.environment["GRABPAD_SHOW"] == "1" {
            overlay.open()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlay?.shutdown()
        hotkey.unregister()
        multitouch.stop()
        watcher.stop()
        if instanceFD >= 0 { Darwin.close(instanceFD) }
    }

    @objc private func openFromMenu() { overlay?.open() }
    @objc private func showSettingsAction() { showSettings() }
    @objc private func rescanAction() { scan() }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func wake() { scan() }

    private func loadLayout() {
        switch store.load() {
        case .loaded(let snapshot), .recovered(let snapshot):
            board = LayoutBoard(snapshot: snapshot)
        case .missing, .failed:
            board = LayoutBoard.fresh(appRefs: [])
        }
    }

    private func buildMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "GrabPad")
        image?.isTemplate = true
        item.button?.image = image
        let menu = NSMenu()
        menu.addItem(withTitle: Copy.open, action: #selector(openFromMenu), keyEquivalent: "")
        menu.addItem(withTitle: Copy.settings, action: #selector(showSettingsAction), keyEquivalent: "")
        menu.addItem(withTitle: Copy.rescan, action: #selector(rescanAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: Copy.quit, action: #selector(quitAction), keyEquivalent: "q")
        for entry in menu.items { entry.target = self }
        item.menu = menu
        statusItem = item

        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settings = appMenu.addItem(withTitle: Copy.settings, action: #selector(showSettingsAction), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = .command
        appMenu.addItem(withTitle: Copy.quit, action: #selector(quitAction), keyEquivalent: "q")
        for entry in appMenu.items { entry.target = self }
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    private func showSettings() {
        if settingsWindow == nil {
            let root = SettingsView(
                model: settingsModel,
                onRecord: { [weak self] in self?.beginRecording() },
                onToggleGesture: { [weak self] enabled in self?.setGesture(enabled) },
                onToggleLogin: { [weak self] enabled in self?.setLogin(enabled) },
                onRescan: { [weak self] in self?.scan() },
                onReset: { [weak self] in self?.confirmReset() },
                onShowLog: { [weak self] in self?.revealLog() }
            )
            let host = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: host)
            window.title = Copy.settingsTitle
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 520, height: 460))
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func beginRecording() {
        guard recordMonitor == nil else { return }
        let previousCode = hotkey.keyCode
        let previousMods = hotkey.modifiers
        hotkey.unregister()
        settingsModel.recording = true
        recordMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.finishRecording(event, fallbackCode: previousCode, fallbackMods: previousMods)
            }
            return nil
        }
    }

    private func finishRecording(_ event: NSEvent, fallbackCode: UInt32, fallbackMods: UInt32) {
        if event.keyCode == UInt16(kVK_Escape) {
            _ = hotkey.register(keyCode: fallbackCode, modifiers: fallbackMods)
            endRecording()
            return
        }
        let mods = HotkeyCenter.carbonModifiers(event.modifierFlags)
        guard mods != 0 else { return }
        if hotkey.register(keyCode: UInt32(event.keyCode), modifiers: mods) {
            endRecording()
        } else {
            _ = hotkey.register(keyCode: fallbackCode, modifiers: fallbackMods)
            endRecording()
            warnHotkey()
        }
    }

    private func endRecording() {
        if let recordMonitor { NSEvent.removeMonitor(recordMonitor) }
        recordMonitor = nil
        settingsModel.recording = false
        settingsModel.shortcutLabel = hotkey.label
    }

    private func setGesture(_ enabled: Bool) {
        gestureEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "gestureEnabled")
        settingsModel.gestureEnabled = enabled
        if enabled {
            gestureAvailable = true
            multitouch.start()
        } else {
            multitouch.stop()
            tracker = GestureTracker()
        }
        refreshGestureStatus()
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settingsModel.loginDetail = ""
        } catch {
            settingsModel.loginDetail = error.localizedDescription
        }
        settingsModel.loginEnabled = SMAppService.mainApp.status == .enabled
    }

    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = Copy.resetTitle
        alert.informativeText = Copy.resetDetail
        alert.addButton(withTitle: Copy.resetConfirm)
        alert.addButton(withTitle: Copy.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        overlay?.resetLayout()
    }

    private func handleTouches(_ touches: [TouchPoint], time: TimeInterval) {
        guard gestureEnabled, gestureAvailable, let overlay else { return }
        if overlay.phase == .closing { return }
        let effect = tracker.update(touches: touches, time: time, isOpen: overlay.isCommittedOpen)
        switch effect {
        case .none:
            break
        case .preview(let progress):
            overlay.preview(progress: progress)
        case .commitOpen:
            pinchCount += 1
            appendLog("decision=open fingers=5")
            overlay.open()
            refreshGestureStatus()
        case .commitClose:
            spreadCount += 1
            appendLog("decision=close fingers=5")
            overlay.close(restorePrevious: true)
            refreshGestureStatus()
        case .cancel:
            overlay.cancelPreview()
        }
    }

    private func refreshGestureStatus() {
        if !gestureAvailable {
            settingsModel.gestureStatus = Copy.gestureUnavailable
        } else if !gestureEnabled {
            settingsModel.gestureStatus = Copy.gestureOff
        } else {
            settingsModel.gestureStatus = Copy.gestureSession(pinches: pinchCount, spreads: spreadCount)
        }
    }

    private func warnHotkey() {
        let alert = NSAlert()
        alert.messageText = Copy.shortcutOccupied
        alert.informativeText = Copy.shortcutOccupiedDetail
        alert.runModal()
    }

    private func scan() {
        if scanning {
            scanAgain = true
            return
        }
        scanning = true
        let roots = scanRoots()
        let extras = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        let excluded = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = AppScanner.scan(roots: roots, extraApps: extras, excludedPaths: [excluded])
            DispatchQueue.main.async {
                guard let self else { return }
                self.scanning = false
                switch result {
                case .success(let apps):
                    CatalogCache.save(apps, to: self.supportURL)
                    self.overlay?.applyCatalog(apps)
                case .failure:
                    let alert = NSAlert()
                    alert.messageText = Copy.scanFailed
                    alert.runModal()
                }
                if self.scanAgain {
                    self.scanAgain = false
                    self.scan()
                }
            }
        }
    }

    private func scanRoots() -> [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/System/Applications"),
        ]
    }

    private func revealLog() {
        let url = supportURL.appendingPathComponent("gesture.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data().write(to: url)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func appendLog(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date()))\t\(message)\tos=\(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        let url = supportURL.appendingPathComponent("gesture.log")
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
