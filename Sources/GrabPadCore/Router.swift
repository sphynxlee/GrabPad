import Foundation

public enum RouterEffect: Equatable, Sendable {
    case ignored
    case show
    case hide
    case clearSearch
    case closeFolder
    case cancelDrag
    case cancelRename
}

/// Open and close are idempotent. Escape peels one layer:
/// IME composition, rename or drag, search, folder, then the launcher itself.
public struct InputRouter: Equatable, Sendable {
    public var isShown = false
    public var hasFolder = false
    public var isSearching = false
    public var isDragging = false
    public var isRenaming = false
    public var isComposing = false

    public init() {}

    public mutating func open() -> RouterEffect {
        guard !isShown else { return .ignored }
        isShown = true
        return .show
    }

    public mutating func close() -> RouterEffect {
        guard isShown else { return .ignored }
        isShown = false
        hasFolder = false
        isSearching = false
        isDragging = false
        isRenaming = false
        isComposing = false
        return .hide
    }

    public mutating func toggle() -> RouterEffect {
        isShown ? close() : open()
    }

    public mutating func escape() -> RouterEffect {
        guard isShown else { return .ignored }
        if isComposing { return .ignored }
        if isRenaming {
            isRenaming = false
            return .cancelRename
        }
        if isDragging {
            isDragging = false
            return .cancelDrag
        }
        if isSearching {
            isSearching = false
            return .clearSearch
        }
        if hasFolder {
            hasFolder = false
            return .closeFolder
        }
        return close()
    }

    public mutating func clickOutsideFolder() -> RouterEffect {
        guard isShown, hasFolder, !isDragging else { return .ignored }
        hasFolder = false
        return .closeFolder
    }
}
