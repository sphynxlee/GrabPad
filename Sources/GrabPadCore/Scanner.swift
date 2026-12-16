import Foundation

public struct ScannedApp: Codable, Equatable, Sendable, Identifiable {
    public var id: String { ref }
    public var ref: String
    public var bundleID: String?
    public var path: String
    public var localizedName: String
    public var bundleName: String
    public var fileName: String

    public init(
        ref: String,
        bundleID: String?,
        path: String,
        localizedName: String,
        bundleName: String,
        fileName: String
    ) {
        self.ref = ref
        self.bundleID = bundleID
        self.path = path
        self.localizedName = localizedName
        self.bundleName = bundleName
        self.fileName = fileName
    }
}

public struct AppCandidate: Equatable, Sendable {
    public var bundleID: String?
    public var path: String
    public var localizedName: String
    public var bundleName: String
    public var fileName: String
    public var isAgent: Bool

    public init(
        bundleID: String?,
        path: String,
        localizedName: String,
        bundleName: String,
        fileName: String,
        isAgent: Bool
    ) {
        self.bundleID = bundleID
        self.path = path
        self.localizedName = localizedName
        self.bundleName = bundleName
        self.fileName = fileName
        self.isAgent = isAgent
    }
}

public enum ScanFailure: Error, Equatable {
    case rootUnreadable(String)
}

public enum AppIdentity {
    public static func makeCatalog(_ candidates: [AppCandidate]) -> [ScannedApp] {
        var byPath: [String: AppCandidate] = [:]
        for candidate in candidates where !candidate.isAgent {
            let path = standardize(candidate.path)
            var copy = candidate
            copy.path = path
            byPath[path] = copy
        }
        let unique = Array(byPath.values)
        let grouped = Dictionary(grouping: unique) { $0.bundleID ?? "" }
        var apps: [ScannedApp] = []
        for candidate in unique {
            let ref: String
            if let bundleID = candidate.bundleID, !bundleID.isEmpty {
                let siblings = grouped[bundleID] ?? []
                if siblings.count > 1 {
                    ref = "app:\(bundleID)|\(candidate.path)"
                } else {
                    ref = "app:\(bundleID)"
                }
            } else {
                ref = "app:path:\(candidate.path)"
            }
            apps.append(
                ScannedApp(
                    ref: ref,
                    bundleID: candidate.bundleID,
                    path: candidate.path,
                    localizedName: candidate.localizedName,
                    bundleName: candidate.bundleName,
                    fileName: candidate.fileName
                )
            )
        }
        apps.sort { lhs, rhs in
            let order = lhs.localizedName.localizedStandardCompare(rhs.localizedName)
            if order == .orderedSame { return lhs.path < rhs.path }
            return order == .orderedAscending
        }
        return apps
    }

    public static func standardize(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}

public enum AppScanner {
    public static func scan(
        roots: [URL],
        extraApps: [URL] = [],
        excludedBundleIDs: Set<String> = ["com.kaiton.GrabPad"],
        excludedPaths: Set<String> = [],
        fileManager: FileManager = .default
    ) -> Result<[ScannedApp], ScanFailure> {
        var candidates: [AppCandidate] = []
        for root in roots {
            var isDirectory: ObjCBool = false
            let exists = fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory)
            if !exists { continue }
            if !fileManager.isReadableFile(atPath: root.path) {
                return .failure(.rootUnreadable(root.path))
            }
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                return .failure(.rootUnreadable(root.path))
            }
            for case let url as URL in enumerator {
                guard url.pathExtension == "app" else { continue }
                if pathIsInsideApp(url) { continue }
                if let candidate = candidate(
                    at: url,
                    excludedBundleIDs: excludedBundleIDs,
                    excludedPaths: excludedPaths
                ) {
                    candidates.append(candidate)
                }
            }
        }
        for url in extraApps {
            guard fileManager.fileExists(atPath: url.path) else { continue }
            if let candidate = candidate(
                at: url,
                excludedBundleIDs: excludedBundleIDs,
                excludedPaths: excludedPaths
            ) {
                candidates.append(candidate)
            }
        }
        return .success(AppIdentity.makeCatalog(candidates))
    }

    private static func pathIsInsideApp(_ url: URL) -> Bool {
        let parts = url.pathComponents.dropLast()
        return parts.contains { $0.hasSuffix(".app") }
    }

    private static func candidate(
        at url: URL,
        excludedBundleIDs: Set<String>,
        excludedPaths: Set<String>
    ) -> AppCandidate? {
        let path = AppIdentity.standardize(url.path)
        if excludedPaths.contains(path) { return nil }
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary
        let localized = bundle?.localizedInfoDictionary
        if let bundleID = info?["CFBundleIdentifier"] as? String, excludedBundleIDs.contains(bundleID) {
            return nil
        }
        if truthy(info?["LSUIElement"]) || truthy(info?["LSBackgroundOnly"]) {
            return nil
        }
        let fileName = url.deletingPathExtension().lastPathComponent
        let localizedName = string(localized?["CFBundleDisplayName"])
            ?? string(info?["CFBundleDisplayName"])
            ?? string(localized?["CFBundleName"])
            ?? string(info?["CFBundleName"])
            ?? fileName
        let bundleName = string(info?["CFBundleName"]) ?? localizedName
        return AppCandidate(
            bundleID: string(info?["CFBundleIdentifier"]),
            path: path,
            localizedName: localizedName,
            bundleName: bundleName,
            fileName: fileName,
            isAgent: false
        )
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func truthy(_ value: Any?) -> Bool {
        switch value {
        case let flag as Bool:
            return flag
        case let number as NSNumber:
            return number.boolValue
        case let text as String:
            let lowered = text.lowercased()
            return lowered == "1" || lowered == "true" || lowered == "yes"
        default:
            return false
        }
    }
}
