# SimHub

A native macOS app (SwiftUI) to monitor and control **all** your iOS and watchOS simulators – including the XCTest clones that Xcode and Simulator.app don't show. It keeps running quietly in the menu bar, showing how many simulators are running and how much CPU they use.

![SimHub](docs/screenshot.png)

## Why SimHub?

Simulators that are started directly – for example by `xcodebuild test`, `xcrun simctl` or scripts – don't show up in Xcode's Device Hub and can't be controlled there. The same goes for the XCTest clones that parallel UI testing creates in their own device set. They keep running in the background, eating CPU and RAM, and you have no simple way to see or stop them.

SimHub finds every simulator in every device set, shows what it's doing and how much it costs, and lets you shut it down, reset or delete it with one click.

## Features

- **All device sets:** default, `XCTestDevices`, and any other sets detected automatically
- **Live overview:** status, runtime, set, created / last used, CPU (per core and total), RAM, screen preview
- **Actions:** boot, shut down, reset, delete – individually or for a selection; "Stop all", "Delete test clones"
- **Sort and search:** click any column header to sort, "Running only" filter
- **Menu bar:** `📱 3 · 42 %` = running simulators · total CPU; `2+1` = one device booting; `⚠︎` above 80 % CPU
- **Background mode:** closing the window keeps the app running without a Dock icon; optional launch at login
- **Lightweight:** without a visible window only a cheap CPU poll runs, no screenshots
- **English and German:** follows the system language (English by default)
- **Accessible:** status is always shown with a symbol or text, never by color alone

## Menu bar

| Display | Meaning |
|---|---|
| `📱 –` | no simulator running |
| `📱 3 · 42 %` | 3 running, together using 42 % of total CPU |
| `📱 2+1 · 30 %` | 2 running, 1 booting |
| `📱 3 · ⚠︎ 91 %` | high load |

The menu lists the running devices (● running, ◐ booting) and offers *Open SimHub*, *Stop all …*, *Launch at login* and *Quit*. ⌘Q quits the app completely.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode with command line tools (`xcrun simctl`)
- to build: Swift 5.9+

## Installation

**Release:** download `SimHub-1.0.1.zip` from the [releases page](../../releases), unzip it and move `SimHub.app` to `/Applications`. The app is ad-hoc signed and not notarized, so on first launch right-click → *Open*, or run:

```sh
xattr -dr com.apple.quarantine /Applications/SimHub.app
```

**Build from source:**

```sh
git clone https://github.com/CybDis/SimHub.git
cd SimHub
./build.sh          # creates SimHub.app
open SimHub.app
```

By default the app is ad-hoc signed. To use your own signing identity, set `SIMHUB_SIGN_ID` – as an environment variable or in a local, untracked file `build.local`:

```sh
SIMHUB_SIGN_ID="<SHA-1 or name of the identity>"
```

## Project layout

| File | Contents |
|---|---|
| `Sources/SimHub/App.swift` | AppDelegate (main window, Dock behavior, menus), menu bar item, UI |
| `Sources/SimHub/Model.swift` | Scanner (`simctl`, process/CPU data) and store with actions |
| `build.sh` | Release build and app bundle |
| `scripts/make-icon.swift` | Draws the app icon |

## License

[MIT](LICENSE)
