import Foundation

public enum GrabPadCopy {
    public static let unnamedFolder = "Untitled Folder"
    public static let canonicalPageSize = 35
}

public struct FolderRecord: Codable, Equatable, Sendable {
    public var name: String
    public var items: [String]

    public init(name: String, items: [String]) {
        self.name = name
        self.items = items
    }
}

public struct LayoutSnapshot: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var lastPageIndex: Int
    public var root: [String]
    public var folders: [String: FolderRecord]

    public init(schemaVersion: Int, lastPageIndex: Int, root: [String], folders: [String: FolderRecord]) {
        self.schemaVersion = schemaVersion
        self.lastPageIndex = lastPageIndex
        self.root = root
        self.folders = folders
    }

    /// Drops dangling folder references, nested folders, duplicate apps, and empty folders.
    /// Returns nil when the schema is not one this process can repair.
    public static func repair(_ snapshot: LayoutSnapshot) -> LayoutSnapshot? {
        guard snapshot.schemaVersion == 1 else { return nil }
        var folders: [String: FolderRecord] = [:]
        var seenApps = Set<String>()
        let folderIDs = snapshot.folders.keys.sorted()
        for id in folderIDs {
            guard let folder = snapshot.folders[id] else { continue }
            var items: [String] = []
            for raw in folder.items where raw.hasPrefix("app:") {
                guard seenApps.insert(raw).inserted else { continue }
                items.append(raw)
            }
            guard !items.isEmpty else { continue }
            let trimmed = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
            folders[id] = FolderRecord(
                name: trimmed.isEmpty ? GrabPadCopy.unnamedFolder : trimmed,
                items: items
            )
        }

        var root: [String] = []
        var seenFolders = Set<String>()
        for raw in snapshot.root {
            if raw.hasPrefix("folder:") {
                let id = String(raw.dropFirst("folder:".count))
                guard folders[id] != nil, seenFolders.insert(id).inserted else { continue }
                root.append(raw)
            } else if raw.hasPrefix("app:") {
                guard seenApps.insert(raw).inserted else { continue }
                root.append(raw)
            }
        }

        var page = snapshot.lastPageIndex
        if page < 0 { page = 0 }
        let pages = Paging.pageCount(itemCount: root.count, pageSize: GrabPadCopy.canonicalPageSize)
        if page >= pages { page = pages - 1 }
        return LayoutSnapshot(schemaVersion: 1, lastPageIndex: page, root: root, folders: folders)
    }
}

public struct DropResult: Equatable, Sendable {
    public var createdFolderID: String?
    public var removedFolderIDs: [String]
    public var editFolderName: Bool

    public static let empty = DropResult(createdFolderID: nil, removedFolderIDs: [], editFolderName: false)

    public init(createdFolderID: String?, removedFolderIDs: [String], editFolderName: Bool) {
        self.createdFolderID = createdFolderID
        self.removedFolderIDs = removedFolderIDs
        self.editFolderName = editFolderName
    }
}

public struct LayoutBoard {
    public var snapshot: LayoutSnapshot
    public var makeFolderID: () -> String

    public init(
        snapshot: LayoutSnapshot,
        makeFolderID: @escaping () -> String = {
            "f" + String(UUID().uuidString.prefix(8)).lowercased()
        }
    ) {
        self.snapshot = snapshot
        self.makeFolderID = makeFolderID
    }

    public static func fresh(appRefs: [String]) -> LayoutBoard {
        LayoutBoard(
            snapshot: LayoutSnapshot(
                schemaVersion: 1,
                lastPageIndex: 0,
                root: appRefs,
                folders: [:]
            )
        )
    }

    public func containsApp(_ ref: String) -> Bool {
        if snapshot.root.contains(ref) { return true }
        return snapshot.folders.values.contains { $0.items.contains(ref) }
    }

    public func appRefsInTraversalOrder() -> [String] {
        var ordered: [String] = []
        for raw in snapshot.root {
            if raw.hasPrefix("app:") {
                ordered.append(raw)
            } else if let id = Self.folderID(raw), let folder = snapshot.folders[id] {
                ordered.append(contentsOf: folder.items)
            }
        }
        return ordered
    }

    /// `index` is the destination index after `ref` has been removed from its old place.
    @discardableResult
    public mutating func place(_ ref: String, inFolder folderID: String?, at index: Int) -> DropResult {
        if let folderID {
            guard ref.hasPrefix("app:"), snapshot.folders[folderID] != nil else { return .empty }
        } else if !ref.hasPrefix("app:"), Self.folderID(ref) == nil {
            return .empty
        }
        guard extract(ref) else { return .empty }
        if let folderID {
            guard snapshot.folders[folderID] != nil else { return .empty }
            var items = snapshot.folders[folderID]?.items ?? []
            let insertion = min(max(0, index), items.count)
            items.insert(ref, at: insertion)
            snapshot.folders[folderID]?.items = items
        } else {
            let insertion = min(max(0, index), snapshot.root.count)
            snapshot.root.insert(ref, at: insertion)
        }
        let removed = cleanup()
        return DropResult(createdFolderID: nil, removedFolderIDs: removed, editFolderName: false)
    }

    /// Creates a folder at the stationary app. Both apps must already be on the root grid.
    @discardableResult
    public mutating func merge(draggedApp: String, ontoApp: String) -> DropResult {
        guard draggedApp != ontoApp,
              draggedApp.hasPrefix("app:"),
              ontoApp.hasPrefix("app:"),
              snapshot.root.contains(ontoApp),
              containsApp(draggedApp)
        else { return .empty }

        guard extract(draggedApp) else { return .empty }
        guard let ontoIndex = snapshot.root.firstIndex(of: ontoApp) else { return .empty }
        snapshot.root.remove(at: ontoIndex)
        var id = makeFolderID()
        while snapshot.folders[id] != nil {
            id += "x"
        }
        snapshot.folders[id] = FolderRecord(
            name: GrabPadCopy.unnamedFolder,
            items: [ontoApp, draggedApp]
        )
        snapshot.root.insert("folder:\(id)", at: ontoIndex)
        let removed = cleanup()
        return DropResult(createdFolderID: id, removedFolderIDs: removed, editFolderName: true)
    }

    @discardableResult
    public mutating func addApp(_ ref: String, toFolder folderID: String) -> DropResult {
        guard ref.hasPrefix("app:"),
              snapshot.folders[folderID] != nil,
              containsApp(ref)
        else { return .empty }
        if snapshot.folders[folderID]?.items.contains(ref) == true { return .empty }
        guard extract(ref) else { return .empty }
        guard snapshot.folders[folderID] != nil else { return .empty }
        snapshot.folders[folderID]?.items.append(ref)
        let removed = cleanup()
        return DropResult(createdFolderID: nil, removedFolderIDs: removed, editFolderName: false)
    }

    @discardableResult
    public mutating func renameFolder(id: String, to name: String) -> String {
        guard var folder = snapshot.folders[id] else { return name }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return folder.name }
        folder.name = String(trimmed.prefix(64))
        snapshot.folders[id] = folder
        return folder.name
    }

    /// Full scans append unknown apps and drop apps that are confirmed missing.
    /// A failed scan must not call this.
    public mutating func reconcile(present: Set<String>, newcomers: [String]) {
        snapshot.root = snapshot.root.filter { raw in
            if raw.hasPrefix("app:") { return present.contains(raw) }
            return true
        }
        for id in Array(snapshot.folders.keys) {
            guard var folder = snapshot.folders[id] else { continue }
            folder.items = folder.items.filter { present.contains($0) }
            snapshot.folders[id] = folder
        }
        _ = cleanup()
        let placed = Set(appRefsInTraversalOrder())
        for ref in newcomers where present.contains(ref) && !placed.contains(ref) && !snapshot.root.contains(ref) {
            snapshot.root.append(ref)
        }
    }

    private mutating func extract(_ ref: String) -> Bool {
        if let index = snapshot.root.firstIndex(of: ref) {
            snapshot.root.remove(at: index)
            return true
        }
        for id in Array(snapshot.folders.keys) {
            guard var folder = snapshot.folders[id], let index = folder.items.firstIndex(of: ref) else {
                continue
            }
            folder.items.remove(at: index)
            snapshot.folders[id] = folder
            return true
        }
        return false
    }

    private mutating func cleanup() -> [String] {
        let empty = snapshot.folders.filter { $0.value.items.isEmpty }.map(\.key)
        for id in empty {
            snapshot.folders[id] = nil
            snapshot.root.removeAll { $0 == "folder:\(id)" }
        }
        return empty
    }

    public static func folderID(_ raw: String) -> String? {
        guard raw.hasPrefix("folder:") else { return nil }
        return String(raw.dropFirst("folder:".count))
    }
}

public enum LoadResult: Equatable, Sendable {
    case missing
    case loaded(LayoutSnapshot)
    case recovered(LayoutSnapshot)
    case failed
}

public struct LayoutStore {
    public let directory: URL
    private let fileManager: FileManager

    public init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    public var layoutURL: URL { directory.appendingPathComponent("layout.json") }
    public var backupURL: URL { directory.appendingPathComponent("layout.json.bak") }

    public func load() -> LoadResult {
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = layoutURL
        let backup = backupURL
        if !fileManager.fileExists(atPath: file.path) {
            if let snapshot = read(backup) { return .recovered(snapshot) }
            return .missing
        }
        if let snapshot = read(file) { return .loaded(snapshot) }
        quarantine(file)
        if let snapshot = read(backup) { return .recovered(snapshot) }
        return .failed
    }

    public func save(_ snapshot: LayoutSnapshot) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = layoutURL
        if fileManager.fileExists(atPath: file.path) {
            if fileManager.fileExists(atPath: backupURL.path) {
                try fileManager.removeItem(at: backupURL)
            }
            try fileManager.copyItem(at: file, to: backupURL)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: file, options: .atomic)
    }

    private func read(_ url: URL) -> LayoutSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(LayoutSnapshot.self, from: data),
              let repaired = LayoutSnapshot.repair(decoded)
        else { return nil }
        return repaired
    }

    private func quarantine(_ url: URL) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = directory.appendingPathComponent("layout.json.corrupt-\(stamp)")
        try? fileManager.moveItem(at: url, to: dest)
    }
}

public enum CatalogCache {
    public static func load(from directory: URL) -> [ScannedApp] {
        let url = directory.appendingPathComponent("catalog.json")
        guard let data = try? Data(contentsOf: url),
              let apps = try? JSONDecoder().decode([ScannedApp].self, from: data)
        else { return [] }
        return apps
    }

    public static func save(_ apps: [ScannedApp], to directory: URL) {
        let url = directory.appendingPathComponent("catalog.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(apps) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
