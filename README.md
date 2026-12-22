# SimHub

Native macOS-App (SwiftUI) zur Übersicht und Steuerung aller iOS/watchOS-Simulatoren,
inklusive der XCTest-Klone, die Device Hub / Simulator.app nicht anzeigen.

- Alle Device-Sets (Standard, XCTestDevices, automatisch erkannte weitere)
- Status, Runtime, Set, erstellt / zuletzt benutzt, CPU, RAM, Bildschirmvorschau
- Start, Stop, Reset, Löschen, „Alle stoppen“, „Test-Klone löschen“
- Spalten per Klick sortierbar, Fortschrittsanzeige

Bauen: `./build.sh` → `SimHub.app` (ad-hoc signiert, macOS 14+, Xcode/Swift 5.9+)
