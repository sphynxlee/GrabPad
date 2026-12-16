# GrabPad

GrabPad is a personal menu-bar app that brings back classic macOS Launchpad. It opens on the display under the pointer, lists the apps installed on this Mac, and leaves the real Dock alone.

The full product spec is in [docs/GrabPad.md](docs/GrabPad.md).

## Requirements

- Apple Silicon
- macOS 26 or later
- Swift 6 command-line tools (`xcode-select --install`)

A full Xcode install is not required.

## Build and run

```bash
./scripts/build-app.sh
open build/GrabPad.app
```

The script builds a release binary, wraps it in `build/GrabPad.app`, and ad-hoc signs it. The app stays in the menu bar. Open it with **⌥Space**, or with **Open GrabPad** in the menu.

`build/` and `.build/` are local artifacts and are not part of the repository.

## Use

- **⌥Space** opens and closes GrabPad. Change the shortcut in Settings if it conflicts with another app.
- A five-finger pinch opens GrabPad, and a five-finger spread closes it. Turn the gesture off in Settings if it clashes with a system trackpad gesture. The shortcut still works.
- Two-finger horizontal swipe, or **⌘←** / **⌘→**, moves one page. The ends do not wrap.
- Type to search, including apps inside folders. Click an icon, or press Return, to launch it.
- Drag one app onto another to make a folder. An empty folder is removed. A folder with one app is kept.
- Click empty wallpaper to close. Esc closes one layer at a time: search, folder, then the launcher.

Each page is a 7 by 5 grid. On a smaller display the grid shrinks so the icons stay readable. Opening GrabPad on another display uses that display’s size.

## Data

GrabPad only changes its own layout. App order is stored at:

`~/Library/Application Support/GrabPad/layout.json`

A backup sits next to that file. Gesture decisions are appended to `gesture.log` in the same folder. There is no account, network access, or telemetry.

## Tests

```bash
swift test
```

The test target points the Swift Testing plugin at the Command Line Tools plugin directory.
