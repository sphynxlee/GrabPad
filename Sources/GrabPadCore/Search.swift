import CoreGraphics
import Foundation

public struct SearchableApp: Equatable, Sendable {
    public var ref: String
    public var localizedName: String
    public var bundleName: String
    public var fileName: String
    public var path: String

    public init(ref: String, localizedName: String, bundleName: String, fileName: String, path: String) {
        self.ref = ref
        self.localizedName = localizedName
        self.bundleName = bundleName
        self.fileName = fileName
        self.path = path
    }
}

public enum AppSearch {
    public static func normalize(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
    }

    /// Exact match, then prefix, then contains. Equal ranks keep the input order.
    /// An empty query returns nothing so the caller can restore the previous page.
    public static func results(query: String, apps: [SearchableApp]) -> [SearchableApp] {
        let needle = normalize(query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        var ranked: [(score: Int, index: Int, app: SearchableApp)] = []
        for (index, app) in apps.enumerated() {
            let fields = [app.localizedName, app.bundleName, app.fileName].map(normalize)
            guard let score = fields.compactMap({ score(field: $0, needle: needle) }).min() else {
                continue
            }
            ranked.append((score, index, app))
        }
        ranked.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            return lhs.index < rhs.index
        }
        return ranked.map(\.app)
    }

    private static func score(field: String, needle: String) -> Int? {
        if field == needle { return 0 }
        if field.hasPrefix(needle) { return 1 }
        if field.contains(needle) { return 2 }
        return nil
    }
}
