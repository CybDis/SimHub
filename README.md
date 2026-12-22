# SimHub

Native macOS-App (SwiftUI) zur Übersicht und Steuerung **aller** iOS- und watchOS-Simulatoren – inklusive der XCTest-Klone, die Xcode und Simulator.app nicht anzeigen. Läuft dezent in der Menüleiste weiter und zeigt dort, wie viele Simulatoren laufen und wie viel CPU sie brauchen.

![SimHub](docs/screenshot.png)

## Funktionen

- **Alle Device-Sets:** Standard, `XCTestDevices` und automatisch erkannte weitere Sets
- **Live-Übersicht:** Status, Runtime, Set, erstellt / zuletzt benutzt, CPU (je Kern und gesamt), RAM, Bildschirmvorschau
- **Aktionen:** Start, Stop, Reset, Löschen – einzeln oder als Auswahl; „Alle stoppen“, „Test-Klone löschen“
- **Sortieren und Suchen:** Spalten per Klick sortierbar, Filter „Nur laufende“
- **Menüleiste:** `📱 3 · 42 %` = laufende Simulatoren · CPU gesamt; `2+1` = ein Gerät bootet; `⚠︎` ab 80 % CPU
- **Hintergrundbetrieb:** Fenster schließen lässt die App ohne Dock-Symbol weiterlaufen; optional Start bei Anmeldung
- **Sparsam:** Ohne sichtbares Fenster nur leichtgewichtige CPU-Abfrage, keine Screenshots
- **Barrierearm:** Status immer mit Symbol oder Text, nie nur über Farbe

## Menüleiste

| Anzeige | Bedeutung |
|---|---|
| `📱 –` | kein Simulator aktiv |
| `📱 3 · 42 %` | 3 laufen, zusammen 42 % der gesamten CPU |
| `📱 2+1 · 30 %` | 2 laufen, 1 bootet |
| `📱 3 · ⚠︎ 91 %` | hohe Last |

Das Menü listet die laufenden Geräte (● läuft, ◐ bootet) und bietet *SimHub öffnen*, *Alle stoppen …*, *Bei Anmeldung starten* und *Beenden*. ⌘Q beendet die App vollständig.

## Voraussetzungen

- macOS 14 (Sonoma) oder neuer
- Xcode mit Command Line Tools (`xcrun simctl`)
- zum Bauen: Swift 5.9+

## Installation

**Release:** `SimHub-1.0.zip` von der [Releases-Seite](../../releases) laden, entpacken, `SimHub.app` nach `/Programme` ziehen. Die App ist ad-hoc signiert und nicht notarisiert – beim ersten Start daher per Rechtsklick → *Öffnen* bestätigen oder:

```sh
xattr -dr com.apple.quarantine /Applications/SimHub.app
```

**Selbst bauen:**

```sh
git clone https://github.com/CybDis/SimHub.git
cd SimHub
./build.sh          # erzeugt SimHub.app
open SimHub.app
```

Standardmäßig wird ad-hoc signiert. Für eine eigene Signatur `SIMHUB_SIGN_ID` setzen – als Umgebungsvariable oder in einer lokalen Datei `build.local` (nicht eingecheckt):

```sh
SIMHUB_SIGN_ID="<SHA-1 oder Name der Identität>"
```

## Aufbau

| Datei | Inhalt |
|---|---|
| `Sources/SimHub/App.swift` | AppDelegate (Hauptfenster, Dock-Verhalten, Menü), Menüleiste, Oberfläche |
| `Sources/SimHub/Model.swift` | Scanner (`simctl`, Prozess-/CPU-Daten) und Store mit Aktionen |
| `build.sh` | Release-Build und App-Bundle |

## Lizenz

[MIT](LICENSE)
