# GrabPad · Product Design and Functional Specification

v1.0 draft | Personal local use | Apple Silicon · macOS 26 and later | Swift + AppKit

**Experience goal.** While browsing the web, pinch inward with five fingers and the familiar launcher appears on the current display. Swipe sideways with two fingers to find an app, or just type. Click an icon and that app comes to the front. If you only wanted a look, spread your fingers and return to the same web page, with the cursor and scroll position unchanged.

## 01 Design baseline

Visual and behavioral reference: [Apple’s macOS Sequoia Launchpad notes](https://support.apple.com/en-ie/guide/mac-mini/aside/apd2d2a58738/2024/mac/15) and the [original folder screenshot](https://help.apple.com/assets/6751DB23764B24F68702812D/6751DB2EEED391E9530F09D9/en_US/4f7948b0e0fcfa43ff825a71f688d9af.png). Calibrate the implementation against the screenshot. The image is for comparison only. The grid, search, two-finger paging, and drag-and-drop follow the classic interaction. The sizes, motion, gesture thresholds, and sort rules below are GrabPad’s initial design values and need tuning on a real machine.

### Home screen, top to bottom

| Region | Appearance and behavior |
|---|---|
| Background | The current display is covered with a softly blurred wallpaper, slightly darkened. Prefer that screen’s desktop image and cache the blurred result. If a dynamic wallpaper cannot be read, fall back to a system material and a translucent dimming layer. Screen recording is not required. |
| Search | Horizontally centered at the top. Suggested size 220 × 28 pt, 24 pt below the top of the safe area. A thin white stroke, a translucent dark fill, a magnifying glass, and the localized placeholder “Search”. Centered while idle. Left-aligned while typing, with a clear button. |
| Apps | 7 columns × 5 rows by default, 35 items per page, filled left to right by row. Icons come from the apps on this Mac and keep their original transparent edges and shadows. One centered line of white 13 pt system text under each icon, with a light shadow, truncated at the end when it is too long. |
| Page dots | Centered under the grid. 6 pt diameter, 16 pt between centers. The current page is white. The others are about 35% white. They are clickable, and hidden when there is only one page. |
| Dock | Keep the system Dock and its existing auto-hide preference. Avoid a Dock on the bottom or the side. Do not draw a fake Dock. |

The home screen shows no GrabPad title, sidebar, category labels, card borders, or a permanent settings button. Hovering does not zoom an icon. Pressing an icon darkens it slightly. A focus ring appears only for keyboard navigation. Settings open from the menu-bar icon or with ⌘,.

**Layout.** The background uses `screen.frame`. Content uses the intersection of `visibleFrame` and the notch safe area. Available width W and height H are in logical points. Grid width is min(0.90W, 1484). Grid height is min(H − 136, 950). The grid is centered between a 76 pt top reserve and a 60 pt bottom reserve. Each cell centers the icon and its label as one group. Icon side length is min(128, cell width × 0.72, cell height − 28). The label sits 5 pt below the icon. If the side length would fall below 48 pt, first compress the padding, then reduce the column and row counts, and temporarily repaginate without rewriting the saved order. The last page starts at the top left and keeps the empty slots. Changing screens changes only the displayed pages. It must not rewrite the sort order.

**Calibration sample.** For a 1440 × 900 pt content area, the grid is 1296 × 764 pt, each cell is about 185 × 153 pt, and the icon is about 125 pt. An external 4K display uses the point size after macOS scaling, and loads sharp icons at `backingScaleFactor`.

### Folders

When collapsed, a folder shows a translucent rounded plate, a 3 × 3 thumbnail of its first nine apps, and its name underneath. Opening it grows from the original icon. The background grid darkens and softens. The foreground is a centered translucent rounded panel, with the name above the panel. Inside, each page is 5 × 3 and pages on its own when there are more apps. Click the name to edit it. Return saves. Esc cancels. An empty name restores the previous value. A click outside the panel only closes the folder.

### Motion and accessibility

On open, the background fades in and the icon group scales from 1.08 to 1 over a target of 200 ms. Close reverses that in 160 ms. Paging follows the finger and snaps in about 180 ms after release. A folder expands in about 200 ms. A reversed gesture continues from the current progress. With Reduce Motion, use a fade only. With Reduce Transparency, darken the background. VoiceOver speaks the name, the kind, the page, and the number of apps in a folder.

## 02 Input and state

| Input | Result |
|---|---|
| Five-finger pinch while hidden | Open on the current Space of the display under the pointer. Restore the last viewed page. The first open starts on page 1. |
| Five-finger spread while shown | Close the whole launcher and cancel an uncommitted drag or edit. A spread while hidden is not intercepted. |
| ⌥Space, or “Open GrabPad” in the menu bar | Global fallback. The shortcut can be changed. If registration conflicts, ask for a new shortcut and keep the menu item. |
| Two-finger horizontal swipe, ⌘← / ⌘→ | Change the page of the current level. The first and last pages rubber-band and do not wrap. One gesture moves at most one page. Later momentum is ignored. |
| Click an app, or Return on the focused item | Launch or activate that app once, then hide on success. On failure, stay open and offer a rescan. |
| Arrow keys | Move focus in the grid. A short last row maps onto the nearest valid item. |
| Click empty wallpaper | Close and restore the previous frontmost app. The search field, the page dots, and the end of a drag are not empty clicks. |
| Esc | Peel one layer at a time: input-method candidates, then rename or drag, then search, then the folder, then the home screen. |

**Search.** Typing after open goes straight into the field. Native text input handles Chinese and Japanese candidates. While composing, Return belongs to the input method. Search includes apps inside folders and matches the localized name, the bundle name, and the file name without its extension. Ignore case, width, and diacritics. An exact match ranks above a prefix, then a contains match, then the original traversal order. Results start on the first page with the first item focused. No matches show “No Results”, and Return does nothing. Clearing the query restores the previous page and folder. Dragging is disabled in search results.

**Drag and drop.** Movement beyond 6 pt starts a drag. Hovering a gap between icons previews an insertion. Hovering the center of another app for 400 ms shows a merge preview. Dropping creates an “Untitled Folder” and selects its name. Dropping on an existing folder adds the app. Dwelling for 600 ms expands that folder. Dwelling in the left or right 32 pt edge for 500 ms turns the page. A full last page can preview a new page. Dragging out of a folder returns the app to the root grid. An empty folder is removed. A folder with one app is kept. Nesting is not allowed. Mouse-up commits once. Esc, losing focus, or disconnecting a display rolls the drag back. Every edit changes only GrabPad’s layout.

## 03 Five-finger gesture feasibility

**Start with a standalone probe.** With GrabPad hidden and Safari in front, check whether enough contacts or a recognition result arrive. Apple’s [NSResponder touch events](https://developer.apple.com/documentation/appkit/nsresponder/touchesbeganwithevent:) are view-oriented, and [resting touches](https://developer.apple.com/documentation/appkit/nsview/wantsrestingtouches) also affect thumb counting. Success in a foreground view does not prove a background listener works. An ordinary zoom event does not prove the user used five fingers.

1. Implement toggle with a global shortcut first. Provide `open`, `close`, and `toggle` with clear idempotence. Repeated `open` and `close` calls have no extra effect. `toggle` switches once per call.
2. Prefer checking whether an existing local gesture tool can map a five-finger pinch and a five-finger spread to two separate shortcuts. If only toggle is available, bind the pinch only, so a spread while hidden does not fire. If a system gesture conflicts, ask the user to turn that gesture off and record the previous setting so it can be restored.
3. If there must be no external dependency, then evaluate a local multitouch adapter on its own. A private interface may stop working after a system update. Compile it separately, make it possible to turn it off, and fall back to the shortcut if it fails. The basic launcher does not require screen recording or Accessibility permission. Document the permission for the input method that is actually used.
4. Attempt a continuous animation only when raw touches are available. Let r be the mean distance of five stable contacts from their centroid, and r₀ the radius of the first stable frame. A pinch at or below 0.70 r₀ opens. A spread at or above 1.30 r₀ closes. The observation window is 80–650 ms. Ignore translation of the whole hand. After a trigger, lock until every finger is up. Too few contacts, or a cancel, springs back. A shortcut alone plays the full animation.

**Pass criteria.** Ten background pinches each in Safari, Finder, and Xcode, at least 29 successes in total, and zero repeated triggers. Then ten each of two-finger zoom, two-finger scroll, three-finger drag, and four-finger desktop switch, none of which may open GrabPad. Record full-screen apps, wake from sleep, and an external trackpad separately. If this fails, mark the build “shortcut only”. The five-finger feature stays unverified.

## 04 Local implementation

| Module | Responsibility |
|---|---|
| AppController | Menu-bar resident, single instance, settings, and an optional login item. A second launch shows the instance that is already running. |
| OverlayController | Borderless AppKit window that can become key, covering the current screen. Content may use `NSCollectionView`. Try `canJoinAllSpaces` and `fullScreenAuxiliary`. Do not call `toggleFullScreen`, which would create a new Space. Test Dock level, full-screen apps, and losing focus across displays. |
| InputRouter | Turn menu, shortcut, and optional gesture input into the same commands. Distinguish hidden, home, and folder. Search and drag are mutually exclusive temporary states. |
| AppCatalog | Index apps in the background. `NSWorkspace` reads icons and open URLs. Search uses an in-memory index and caches icons for the current page and its neighbors on demand. |
| LayoutStore | Save the root list, folders, and last page index. Write atomically and keep the latest valid backup. |
| Settings | A SwiftUI form with the shortcut, gesture status, login item, rescan, and reset layout. Confirm before reset, and back up first. |

**App discovery.** The first scan covers `/Applications`, `~/Applications`, `/System/Applications`, and `/System/Library/CoreServices/Finder.app`. Walk ordinary subdirectories and stop at a `.app`. Skip hidden items, background agents, and GrabPad itself. Match updates by bundle ID. Installations that share an ID are distinguished by standardized path. An app with no ID uses its path. The initial sort is by localized name. Items with the same display name show the path in the tooltip. Watch the directories and debounce changes. Check again after wake. New apps are appended. Missing apps are hidden first and removed after a successful full scan. If a directory cannot be read, keep the previous data.

**Persistence example.** The file is `~/Library/Application Support/GrabPad/layout.json`. A rebuildable cache of the app catalog may be stored separately. The root list is paged in order. A folder occupies one cell.

```json
{
  "schemaVersion": 1,
  "lastPageIndex": 0,
  "root": ["app:com.apple.Safari", "folder:dev"],
  "folders": {
    "dev": {
      "name": "Developer Tools",
      "items": ["app:com.apple.dt.Xcode", "app:com.apple.Terminal"]
    }
  }
}
```

Each app appears once. Folder references must be valid. If loading fails, try the backup, then rebuild the default order and keep the corrupt file. Closing clears the search string. After a successful launch, do not steal focus back. Restore the previous app only on a pure cancel.

**Scope.** Fully local. No account, network request, or telemetry. Icons are the ones the current system provides, so they may differ from an older system. The first version does not edit the system Dock database, import an old layout, auto-categorize apps, or offer an uninstall button.

## 05 Delivery order and acceptance

1. **Input probe.** Finish section 03 first. Record the system version, device, input channel, permissions, and success rate. Confirm whether a five-finger entry can be implemented on its own.
2. **Usable home screen.** Open with the shortcut. Load real apps, page, search, and launch. Check the empty state and page count with 0, 1, 35, 36, and 71 apps. A warm start should reach the first frame in under 100 ms from the command. Index updates must not block animation.
3. **Organize and restore.** Drag Terminal onto Xcode and name the folder “Developer Tools”. Restart and check the position and the name. Searching for Terminal launches it directly. After dragging both apps out, the empty folder disappears. The apps on disk stay where they are.
4. **Calibration on hardware.** Compare the built-in MacBook display and an external 4K display with the original screenshot. Check light and dark wallpapers, a side Dock, an input method, a full-screen browser, switching Spaces, disconnecting the external display, and Reduce Motion. Open and close 50 times in a row and check for leftover windows, focus, and memory growth.
5. **Personal build.** Connect the gesture method that passed the test and repeat the section 03 acceptance. With the gesture module off, the shortcut still works. After quitting GrabPad, no window or input listener remains.
