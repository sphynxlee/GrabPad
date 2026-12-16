import Foundation

enum Copy {
    static let search = "Search"
    static let noResults = "No Results"
    static let noApps = "No Apps"
    static let open = "Open GrabPad"
    static let settings = "Settings…"
    static let rescan = "Rescan"
    static let reset = "Reset Layout"
    static let quit = "Quit GrabPad"
    static let showLog = "Show Gesture Log"
    static let shortcut = "Shortcut"
    static let shortcutChange = "Change"
    static let shortcutWaiting = "Waiting"
    static let shortcutPrompt = "Press a new shortcut"
    static let gestureToggle = "Five-finger gesture"
    static let login = "Launch at login"
    static let resetButton = "Reset Layout…"
    static let shortcutOccupied = "Shortcut is already in use"
    static let shortcutOccupiedDetail = "Choose a different shortcut. Open GrabPad in the menu bar still works."
    static let cannotOpen = "Can’t Open This App"
    static let cannotOpenDetail = "Launch failed. Rescan the Applications folders and try again."
    static let resetTitle = "Reset Layout?"
    static let resetDetail = "Apps will be sorted by name again. The current layout is backed up first."
    static let resetConfirm = "Reset"
    static let cancel = "Cancel"
    static let scanFailed = "The Applications folders can’t be read right now. The current list is unchanged."
    static let gestureOn = "Listening to the trackpad. Pinch with five fingers to open, and spread to close."
    static let gestureOff = "The five-finger gesture is off. Use the shortcut or the menu bar."
    static let gestureUnavailable = "Five-finger gestures aren’t available. Use the shortcut."
    static let gestureConflict = "If this clashes with a system gesture, turn that gesture off in Trackpad settings."
    static let settingsTitle = "Settings"

    static func gestureSession(pinches: Int, spreads: Int) -> String {
        "\(gestureOn) \(pinches) pinches and \(spreads) spreads this session. \(gestureConflict)"
    }

    static func pageLabel(page: Int, count: Int) -> String {
        "Page \(page) of \(count)"
    }

    static func folderAccessibility(name: String, count: Int) -> String {
        "\(name), folder, \(count) apps"
    }

    static func appAccessibility(name: String) -> String {
        "\(name), application"
    }
}
