import Foundation
import Testing
@testable import GrabPadCore

private func circle(count: Int, radius: CGFloat, origin: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> [TouchPoint] {
    (0..<count).map { index in
        let angle = CGFloat(index) / CGFloat(count) * 2 * .pi
        return TouchPoint(
            id: index,
            x: origin.x + cos(angle) * radius,
            y: origin.y + sin(angle) * radius
        )
    }
}

@Test func gridMatchesTheCalibrationSample() {
    let metrics = GridMetrics.compute(contentSize: CGSize(width: 1440, height: 900))
    #expect(metrics.columns == 7)
    #expect(metrics.rows == 5)
    #expect(abs(metrics.gridSize.width - 1296) < 0.05)
    #expect(abs(metrics.gridSize.height - 764) < 0.05)
    #expect(abs(metrics.cellSize.width - (1296 / 7)) < 0.05)
    #expect(abs(metrics.cellSize.height - (764 / 5)) < 0.05)
    #expect(abs(metrics.iconSize - 124.8) < 0.2)
    #expect(metrics.topReserve == 76)
    #expect(metrics.bottomReserve == 60)
}

@Test func largeScreensGrowTheSameGridProportions() {
    let external = GridMetrics.compute(contentSize: CGSize(width: 2560, height: 1440))
    let laptop = GridMetrics.compute(contentSize: CGSize(width: 2056, height: 1215))
    #expect(external.columns == 7)
    #expect(external.rows == 5)
    #expect(laptop.columns == 7)
    #expect(laptop.rows == 5)
    #expect(abs(external.gridSize.width - 2304) < 0.1)
    #expect(external.iconSize > laptop.iconSize)
    #expect(laptop.iconSize > 160)
    #expect(laptop.gridSize.width < external.gridSize.width)
}

@Test func tinyContentShrinksTheGridUntilTheIconFits() {
    let metrics = GridMetrics.compute(contentSize: CGSize(width: 400, height: 300))
    #expect(metrics.columns < 7)
    #expect(metrics.iconSize >= 48)
}

@Test func pageCountsCoverTheEmptyAndFullBoundaries() {
    let size = 35
    #expect(Paging.pageCount(itemCount: 0, pageSize: size) == 1)
    #expect(Paging.pageCount(itemCount: 1, pageSize: size) == 1)
    #expect(Paging.pageCount(itemCount: 35, pageSize: size) == 1)
    #expect(Paging.pageCount(itemCount: 36, pageSize: size) == 2)
    #expect(Paging.pageCount(itemCount: 71, pageSize: size) == 3)
    #expect(!Paging.showsDots(itemCount: 0, pageSize: size))
    #expect(!Paging.showsDots(itemCount: 35, pageSize: size))
    #expect(Paging.showsDots(itemCount: 36, pageSize: size))
    #expect(Paging.turn(deltaX: -100, threshold: 70, page: 0, pageCount: 3) == 1)
    #expect(Paging.turn(deltaX: 100, threshold: 70, page: 0, pageCount: 3) == 0)
    #expect(Paging.turn(deltaX: 100, threshold: 70, page: 1, pageCount: 3) == 0)
    #expect(Paging.turn(deltaX: -10, threshold: 70, page: 1, pageCount: 3) == 1)
}

@Test func downwardFocusLandsOnTheShortLastRow() {
    let landed = GridFocus.move(from: 6, itemCount: 10, columns: 7, direction: .down)
    #expect(landed == 9)
    let stayed = GridFocus.move(from: 8, itemCount: 10, columns: 7, direction: .down)
    #expect(stayed == 8)
    #expect(GridFocus.move(from: nil, itemCount: 10, columns: 7, direction: .right) == 0)
}

@Test func contentRectKeepsTheMenuBarAndDockOutsideTheGrid() {
    let screen = ScreenMetrics(
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795),
        safeArea: Insets(top: 25, left: 0, bottom: 0, right: 0)
    )
    let rect = ScreenLayout.contentRect(screen: screen, windowFrame: screen.frame, flippedHeight: 900)
    #expect(abs(rect.minX) < 0.1)
    #expect(abs(rect.minY - 25) < 0.1)
    #expect(abs(rect.width - 1440) < 0.1)
    #expect(abs(rect.height - 795) < 0.1)
}

@Test func searchRanksExactPrefixThenContainsAndKeepsOrder() {
    let apps = [
        SearchableApp(ref: "a", localizedName: "Safari Technology Preview", bundleName: "SafariTechnologyPreview", fileName: "Safari Technology Preview", path: "/a"),
        SearchableApp(ref: "b", localizedName: "Safari", bundleName: "Safari", fileName: "Safari", path: "/b"),
        SearchableApp(ref: "c", localizedName: "终端", bundleName: "Terminal", fileName: "Terminal", path: "/c"),
        SearchableApp(ref: "d", localizedName: "Notes", bundleName: "Notes", fileName: "Notes", path: "/d"),
    ]
    let safari = AppSearch.results(query: "safari", apps: apps).map(\.ref)
    #expect(safari == ["b", "a"])
    #expect(AppSearch.results(query: "Ｓａｆａｒｉ", apps: apps).map(\.ref) == ["b", "a"])
    #expect(AppSearch.results(query: "terminal", apps: apps).map(\.ref) == ["c"])
    #expect(AppSearch.results(query: "终端", apps: apps).map(\.ref) == ["c"])
    #expect(AppSearch.results(query: "   ", apps: apps).isEmpty)
    #expect(AppSearch.results(query: "nope", apps: apps).isEmpty)

    let ties = [
        SearchableApp(ref: "1", localizedName: "Alpha One", bundleName: "A", fileName: "A", path: "/1"),
        SearchableApp(ref: "2", localizedName: "Alpha Two", bundleName: "B", fileName: "B", path: "/2"),
    ]
    #expect(AppSearch.results(query: "alpha", apps: ties).map(\.ref) == ["1", "2"])
}

@Test func mergeNamesTheFolderAndASingleLeftoverFolderRemains() {
    var board = LayoutBoard(
        snapshot: LayoutSnapshot(
            schemaVersion: 1,
            lastPageIndex: 0,
            root: ["app:com.apple.dt.Xcode", "app:com.apple.Terminal"],
            folders: [:]
        ),
        makeFolderID: { "dev" }
    )
    let created = board.merge(draggedApp: "app:com.apple.Terminal", ontoApp: "app:com.apple.dt.Xcode")
    #expect(created.createdFolderID == "dev")
    #expect(created.editFolderName)
    #expect(board.snapshot.root == ["folder:dev"])
    #expect(board.snapshot.folders["dev"]?.name == "Untitled Folder")
    #expect(board.snapshot.folders["dev"]?.items == ["app:com.apple.dt.Xcode", "app:com.apple.Terminal"])

    let renamed = board.renameFolder(id: "dev", to: "开发工具")
    #expect(renamed == "开发工具")
    #expect(board.renameFolder(id: "dev", to: "   ") == "开发工具")

    board.place("app:com.apple.Terminal", inFolder: nil, at: 1)
    #expect(board.snapshot.folders["dev"]?.items == ["app:com.apple.dt.Xcode"])
    #expect(board.snapshot.root.contains("folder:dev"))

    board.place("app:com.apple.dt.Xcode", inFolder: nil, at: 0)
    #expect(board.snapshot.folders.isEmpty)
    #expect(board.snapshot.root.contains("app:com.apple.dt.Xcode"))
    #expect(board.snapshot.root.contains("app:com.apple.Terminal"))
}

@Test func mergeRefusesNestingAndDuplicateAppsStaySingle() {
    var board = LayoutBoard(
        snapshot: LayoutSnapshot(
            schemaVersion: 1,
            lastPageIndex: 0,
            root: ["folder:dev", "app:com.apple.Finder"],
            folders: [
                "dev": FolderRecord(name: "开发工具", items: ["app:com.apple.dt.Xcode", "app:com.apple.Terminal"])
            ]
        )
    )
    let nested = board.merge(draggedApp: "app:com.apple.Finder", ontoApp: "app:com.apple.Terminal")
    #expect(nested == .empty)
    #expect(board.snapshot.folders.count == 1)

    let added = board.addApp("app:com.apple.Finder", toFolder: "dev")
    #expect(added.removedFolderIDs.isEmpty)
    #expect(board.snapshot.folders["dev"]?.items.last == "app:com.apple.Finder")
    #expect(!board.snapshot.root.contains("app:com.apple.Finder"))
    #expect(board.appRefsInTraversalOrder().filter { $0 == "app:com.apple.Finder" }.count == 1)
}

@Test func reconcileAppendsNewAppsAndDropsMissingOnes() {
    var board = LayoutBoard.fresh(appRefs: ["app:com.apple.Safari", "app:com.apple.Mail"])
    board.reconcile(present: ["app:com.apple.Safari", "app:com.apple.Notes"], newcomers: ["app:com.apple.Notes"])
    #expect(board.snapshot.root == ["app:com.apple.Safari", "app:com.apple.Notes"])
}

@Test func repairDropsDuplicatesAndKeepsTheSampleDocument() throws {
    let sample = """
    {
      "schemaVersion": 1,
      "lastPageIndex": 0,
      "root": ["app:com.apple.Safari", "folder:dev"],
      "folders": {
        "dev": {
          "name": "开发工具",
          "items": ["app:com.apple.dt.Xcode", "app:com.apple.Terminal"]
        }
    }
    }
    """.data(using: .utf8)!
    let decoded = try JSONDecoder().decode(LayoutSnapshot.self, from: sample)
    let repaired = try #require(LayoutSnapshot.repair(decoded))
    #expect(repaired.root == ["app:com.apple.Safari", "folder:dev"])
    #expect(repaired.folders["dev"]?.name == "开发工具")

    let messy = LayoutSnapshot(
        schemaVersion: 1,
        lastPageIndex: 9,
        root: ["app:com.apple.Safari", "app:com.apple.Safari", "folder:missing", "folder:dev"],
        folders: [
            "dev": FolderRecord(name: "  ", items: ["app:com.apple.Mail", "app:com.apple.Mail", "folder:nope"])
        ]
    )
    let clean = try #require(LayoutSnapshot.repair(messy))
    #expect(clean.root == ["app:com.apple.Safari", "folder:dev"])
    #expect(clean.folders["dev"]?.items == ["app:com.apple.Mail"])
    #expect(clean.folders["dev"]?.name == "Untitled Folder")
    #expect(clean.lastPageIndex == 0)
    #expect(LayoutSnapshot.repair(LayoutSnapshot(schemaVersion: 2, lastPageIndex: 0, root: [], folders: [:])) == nil)
}

@Test func corruptLayoutFallsBackToTheBackup() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("grabpad-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = LayoutStore(directory: directory)
    let snapshot = LayoutSnapshot(
        schemaVersion: 1,
        lastPageIndex: 1,
        root: ["app:com.apple.Safari"],
        folders: [:]
    )
    try store.save(snapshot)
    let rewritten = LayoutSnapshot(schemaVersion: 1, lastPageIndex: 0, root: ["app:com.apple.Mail"], folders: [:])
    try store.save(rewritten)
    try Data("not-json".utf8).write(to: store.layoutURL)
    let loaded = store.load()
    guard case .recovered(let restored) = loaded else {
        Issue.record("expected the backup, got \(loaded)")
        return
    }
    #expect(restored.root == ["app:com.apple.Safari"])
}

@Test func scannerSkipsAgentsAndNestedAppsAndQualifiesDuplicateIDs() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("grabpad-scan-\(UUID().uuidString)")
    let apps = root.appendingPathComponent("Applications")
    try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try writeApp(named: "Alpha", id: "com.test.alpha", agent: false, in: apps)
    try writeApp(named: "Helper", id: "com.test.helper", agent: true, in: apps)
    let nested = apps.appendingPathComponent("Tools", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try writeApp(named: "Beta", id: "com.test.beta", agent: false, in: nested)
    let alpha = apps.appendingPathComponent("Alpha.app")
    try writeApp(named: "Inner", id: "com.test.inner", agent: false, in: alpha.appendingPathComponent("Contents"))
    let other = root.appendingPathComponent("Other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try writeApp(named: "AlphaCopy", id: "com.test.alpha", agent: false, in: other)

    let scanned = try AppScanner.scan(roots: [apps, other]).get()
    let names = Set(scanned.map(\.fileName))
    #expect(names.contains("Alpha"))
    #expect(names.contains("Beta"))
    #expect(names.contains("AlphaCopy"))
    #expect(!names.contains("Helper"))
    #expect(!names.contains("Inner"))
    let alphaRefs = scanned.filter { $0.bundleID == "com.test.alpha" }.map(\.ref)
    #expect(alphaRefs.count == 2)
    #expect(alphaRefs.allSatisfy { $0.contains("|") })
}

@Test func pinchOpensAndSpreadClosesOnlyForFiveFingers() {
    var tracker = GestureTracker()
    #expect(tracker.update(touches: circle(count: 5, radius: 0.20), time: 0, isOpen: false) == .none)
    let opened = tracker.update(touches: circle(count: 5, radius: 0.12), time: 0.10, isOpen: false)
    #expect(opened == .commitOpen)
    #expect(tracker.update(touches: circle(count: 5, radius: 0.12), time: 0.20, isOpen: true) == .none)
    #expect(tracker.update(touches: [], time: 0.30, isOpen: true) == .none)

    var again = GestureTracker()
    _ = again.update(touches: circle(count: 5, radius: 0.15), time: 1, isOpen: true)
    let closed = again.update(touches: circle(count: 5, radius: 0.22), time: 1.1, isOpen: true)
    #expect(closed == .commitClose)

    var hiddenSpread = GestureTracker()
    _ = hiddenSpread.update(touches: circle(count: 5, radius: 0.15), time: 0, isOpen: false)
    let spread = hiddenSpread.update(touches: circle(count: 5, radius: 0.24), time: 0.1, isOpen: false)
    if case .commitClose = spread {
        Issue.record("spread while hidden must not close")
    }
    if case .commitOpen = spread {
        Issue.record("spread while hidden must not open")
    }

    for count in [2, 3, 4, 6] {
        var other = GestureTracker()
        _ = other.update(touches: circle(count: count, radius: 0.20), time: 0, isOpen: false)
        let effect = other.update(touches: circle(count: count, radius: 0.05), time: 0.2, isOpen: false)
        #expect(effect != .commitOpen)
    }
}

@Test func pinchDoesNotOpenOnTranslationOrOutsideTheWindow() {
    var swipe = GestureTracker()
    _ = swipe.update(touches: circle(count: 5, radius: 0.20), time: 0, isOpen: false)
    let moved = circle(count: 5, radius: 0.20, origin: CGPoint(x: 0.8, y: 0.5))
    let swiped = swipe.update(touches: moved, time: 0.1, isOpen: false)
    #expect(swiped != .commitOpen)

    var late = GestureTracker()
    _ = late.update(touches: circle(count: 5, radius: 0.20), time: 0, isOpen: false)
    let tooLate = late.update(touches: circle(count: 5, radius: 0.10), time: 0.80, isOpen: false)
    #expect(tooLate != .commitOpen)

    var early = GestureTracker()
    _ = early.update(touches: circle(count: 5, radius: 0.20), time: 0, isOpen: false)
    let tooSoon = early.update(touches: circle(count: 5, radius: 0.10), time: 0.03, isOpen: false)
    #expect(tooSoon != .commitOpen)

    var released = GestureTracker()
    _ = released.update(touches: circle(count: 5, radius: 0.20), time: 0, isOpen: false)
    let preview = released.update(touches: circle(count: 5, radius: 0.16), time: 0.1, isOpen: false)
    if case .preview = preview {
    } else {
        Issue.record("expected a preview before the threshold")
    }
    #expect(released.update(touches: [], time: 0.2, isOpen: false) == .cancel)
}

@Test func escapePeelsOneLayerAndOpenCloseAreIdempotent() {
    var router = InputRouter()
    #expect(router.open() == .show)
    #expect(router.open() == .ignored)
    #expect(router.close() == .hide)
    #expect(router.close() == .ignored)
    #expect(router.toggle() == .show)
    #expect(router.toggle() == .hide)

    router = InputRouter()
    _ = router.open()
    router.isComposing = true
    #expect(router.escape() == .ignored)
    router.isComposing = false
    router.isDragging = true
    #expect(router.escape() == .cancelDrag)
    #expect(router.isShown)
    router.isSearching = true
    router.hasFolder = true
    #expect(router.escape() == .clearSearch)
    #expect(router.escape() == .closeFolder)
    #expect(router.escape() == .hide)
    #expect(!router.isShown)
}

@Test func touchDecoderReadsTheKnownOffsets() {
    var data = Data(count: TouchDecoder.recordStride)
    data.replaceSubrange(16..<20, with: int32Bytes(7))
    data.replaceSubrange(20..<24, with: int32Bytes(4))
    data.replaceSubrange(32..<36, with: floatBytes(0.25))
    data.replaceSubrange(36..<40, with: floatBytes(0.75))
    let touches = TouchDecoder.decode(data, count: 1)
    #expect(touches.count == 1)
    #expect(touches[0].id == 7)
    #expect(touches[0].state == 4)
    #expect(touches[0].isDown)
    #expect(abs(touches[0].x - 0.25) < 0.001)
    #expect(abs(touches[0].y - 0.75) < 0.001)
}

private func int32Bytes(_ value: Int32) -> Data {
    var value = value
    return Data(bytes: &value, count: 4)
}

private func floatBytes(_ value: Float) -> Data {
    var value = value
    return Data(bytes: &value, count: 4)
}

private func writeApp(named name: String, id: String, agent: Bool, in directory: URL) throws {
    let app = directory.appendingPathComponent("\(name).app")
    let contents = app.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let agentLine = agent ? "<key>LSUIElement</key><true/>" : ""
    let plist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>\(id)</string>
    <key>CFBundleName</key><string>\(name)</string>
    <key>CFBundleDisplayName</key><string>\(name)</string>
    \(agentLine)
    </dict></plist>
    """
    try Data(plist.utf8).write(to: contents.appendingPathComponent("Info.plist"))
}
