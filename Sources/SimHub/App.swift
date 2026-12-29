import SwiftUI
import ServiceManagement

// Besitzt Store und Hauptfenster (AppKit-eigen, einmal erzeugt und wiederverwendet).
// Fenster zu → .accessory (nur Menüleiste), Fenster auf → .regular (Dock-Icon).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = Store()
    private(set) var window: NSWindow?
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ note: Notification) {
        // Beim Start über SMAppService trägt das Open-Event propData 'lgit' (keyAELaunchedAsLoginItem).
        // Nicht robuster als das: der Parent ist in beiden Fällen launchd, und SMAppService.status
        // sagt nur, ob ein Login-Item eingerichtet ist, nicht, ob dieser Start davon kam.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.eventID == AEEventID(kAEOpenApplication),
           event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == 0x6C676974 /* 'lgit' */ {
            launchedAsLoginItem = true
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        installMainMenu()
        store.start()
        if !launchedAsLoginItem { showMain() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMain() }
        return false
    }

    func showMain() {
        NSApp.setActivationPolicy(.regular)
        let w = window ?? makeWindow()
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        // From the menu bar extra another app is still active, and cooperative activation
        // (NSApp.activate()) is ignored then. Wait for the menu to close and the policy
        // change to take effect, then raise the window explicitly.
        DispatchQueue.main.async {
            w.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: ContentView().environment(store).frame(minWidth: 1290, minHeight: 400))
        let w = NSWindow(contentViewController: host)
        w.title = "SimHub"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.delegate = self
        w.setContentSize(NSSize(width: 1300, height: 700))
        w.center()                              // Erststart; ein gespeicherter Rahmen überschreibt das
        w.setFrameAutosaveName("SimHub.main")
        window = w
        store.window = w
        return w
    }

    func windowWillClose(_ note: Notification) {
        // Beim Schließen ist das Fenster noch sichtbar: erst danach prüfen.
        DispatchQueue.main.async { [self] in
            if window?.isVisible != true { NSApp.setActivationPolicy(.accessory) }
        }
    }

    // Without a Window scene there is no reliable standard menu: create ⌘W/⌘Q and Edit (search field) ourselves.
    private func installMainMenu() {
        func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let m = NSMenu(title: title)
            items.forEach { m.addItem($0) }
            let i = NSMenuItem(); i.submenu = m
            return i
        }
        let main = NSMenu()
        main.addItem(submenu("SimHub", [
            item(String(localized: "Hide SimHub"), #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item(String(localized: "Quit SimHub"), #selector(NSApplication.terminate(_:)), "q"),
        ]))
        main.addItem(submenu(String(localized: "Edit"), [
            item(String(localized: "Undo"), Selector(("undo:")), "z"),
            item(String(localized: "Redo"), Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item(String(localized: "Cut"), #selector(NSText.cut(_:)), "x"),
            item(String(localized: "Copy"), #selector(NSText.copy(_:)), "c"),
            item(String(localized: "Paste"), #selector(NSText.paste(_:)), "v"),
            item(String(localized: "Select All"), #selector(NSText.selectAll(_:)), "a"),
        ]))
        main.addItem(submenu(String(localized: "Window"), [
            item(String(localized: "Close"), #selector(NSWindow.performClose(_:)), "w"),
            item(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"),
        ]))
        NSApp.mainMenu = main
    }
}

@main
struct SimHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // Einzige Scene: das Hauptfenster gehört dem AppDelegate.
    var body: some Scene {
        MenuBarExtra {
            MenuContent(delegate: delegate).environment(delegate.store)
        } label: {
            MenuLabel().environment(delegate.store)
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuLabel: View {
    @Environment(Store.self) private var store

    var body: some View {
        let s = store.summary
        HStack(spacing: 4) {
            Image(systemName: s.running + s.booting > 0 ? "iphone.radiowaves.left.and.right" : "iphone")
            if s.running + s.booting > 0 {
                Text(verbatim: "\(s.booting > 0 ? "\(s.running)+\(s.booting)" : "\(s.running)") · \(s.cpu > 80 ? "⚠︎ " : "")\(s.cpu) %").monospacedDigit()
            } else {
                Text("–")
            }
        }
    }
}

// Alert vor allen anderen Fenstern, auch wenn die App im Hintergrund (.accessory) läuft.
@MainActor
func presentAlert(_ a: NSAlert) -> NSApplication.ModalResponse {
    NSApp.activate()
    a.window.level = .floating
    return a.runModal()
}

struct MenuContent: View {
    let delegate: AppDelegate
    @Environment(Store.self) private var store
    @State private var refresh = 0     // forces re-reading the login item status

    private func confirmStopAll(_ n: Int) {
        let a = NSAlert()
        a.messageText = String(localized: "Stop all running simulators (\(n))?")
        a.informativeText = String(localized: "Running UI tests (xcodebuild) may abort.")
        a.addButton(withTitle: String(localized: "Stop All")); a.addButton(withTitle: String(localized: "Cancel"))
        a.buttons[0].hasDestructiveAction = true
        if presentAlert(a) == .alertFirstButtonReturn { store.stopAll() }
    }

    private var loginItem: Binding<Bool> {
        Binding(get: { _ = refresh; return SMAppService.mainApp.status == .enabled }, set: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch {
                let a = NSAlert()
                a.messageText = String(localized: "Could not change Launch at Login")
                a.informativeText = error.localizedDescription
                _ = presentAlert(a)
            }
            refresh += 1
        })
    }

    var body: some View {
        let live = store.visible.filter { $0.state == "Booted" || $0.state == "Booting" }
        let active = store.visible.filter { $0.isRunning }.count
        Text(verbatim: String(localized: "Simulators active: \(store.summary.running)") + " · CPU \(store.summary.cpu) %")
        Divider()
        ForEach(live) { d in
            Text(verbatim: "\(d.state == "Booted" ? "●" : "◐") \(d.name)  \(d.runtime)  \(Int((d.cpu / Double(Store.cores)).rounded())) %")
        }
        if !live.isEmpty { Divider() }
        Button("Open SimHub") {
            delegate.showMain()
        }.keyboardShortcut("o")
        Button("Stop All…") { confirmStopAll(active) }.disabled(active == 0)
        Divider()
        Toggle("Launch at Login", isOn: loginItem)
        Button("Quit SimHub") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}


// Gemeinsame Maße für Spaltenköpfe und Zeilen.
enum Col {
    static let spacing: CGFloat = 8
    static let status: CGFloat = 90
    static let nameMin: CGFloat = 150
    static let runtime: CGFloat = 90
    static let set: CGFloat = 130
    static let date: CGFloat = 95
    static let cpu: CGFloat = 70
    static let cpuTotal: CGFloat = 80
    static let mem: CGFloat = 75
    static let preview: CGFloat = 30
    static let actions: CGFloat = 184
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var confirmStopAll = false
    @State private var confirmDelete: Device?
    @State private var confirmErase: Device?
    @State private var confirmPurge = false
    @State private var selection = Set<String>()
    @State private var query = ""
    @State private var confirmBulkDelete = false
    private enum Field { case search, list }
    @FocusState private var focus: Field?
    @State private var rowFrame = CGRect.zero     // Lage des Zeileninhalts, inkl. Listenrand und Scrollbalken
    enum SortKey: String { case status, name, runtime, set, created, lastUsed, cpu, cpuTotal, mem }
    @AppStorage("sortKey") private var sortKey: SortKey?
    @AppStorage("sortAscending") private var ascending = true

    func head(_ title: LocalizedStringResource, _ key: SortKey, _ w: CGFloat, _ al: Alignment = .leading, min: Bool = false) -> some View {
        Button {
            // ▲ → ▼ → keine Sortierung
            if sortKey != key { sortKey = key; ascending = true }
            else if ascending { ascending = false }
            else { sortKey = nil; ascending = true }
        } label: {
            Text(verbatim: String(localized: title) + (sortKey == key ? (ascending ? " ▲" : " ▼") : ""))
                .frame(minWidth: w, maxWidth: min ? .infinity : w, alignment: al)
                .contentShape(Rectangle())   // ganze Spaltenbreite klickbar
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func emptyState(running: Int, total: Int) -> some View {
        if total == 0 {
            ContentUnavailableView("No Simulators Found", systemImage: "iphone.slash")
        } else if store.onlyRunning && running == 0 {
            ContentUnavailableView("No Running Simulators", systemImage: "stop.circle")
        } else {
            ContentUnavailableView("No Results", systemImage: "magnifyingglass")
        }
    }

    private func presence(_ item: Binding<Device?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    func compare(_ a: Device, _ b: Device, _ k: SortKey) -> ComparisonResult {
        func order<T: Comparable>(_ x: T, _ y: T) -> ComparisonResult {
            x < y ? .orderedAscending : (x > y ? .orderedDescending : .orderedSame)
        }
        switch k {
        case .status: return order(Device.stateOrder[a.state] ?? 9, Device.stateOrder[b.state] ?? 9)
        case .name: return a.name.localizedStandardCompare(b.name)
        case .runtime: return a.runtime.localizedStandardCompare(b.runtime)
        case .set: return order(a.setLabel, b.setLabel)
        case .created: return order(a.created ?? .distantPast, b.created ?? .distantPast)
        case .lastUsed: return order(a.lastUsed ?? .distantPast, b.lastUsed ?? .distantPast)
        // grob gerundet, damit die Zeilen bei kleinen Schwankungen nicht ständig springen
        case .cpu, .cpuTotal: return order((a.cpu / 5).rounded(), (b.cpu / 5).rounded())
        case .mem: return order((Double(a.memMB) / 50).rounded(), (Double(b.memMB) / 50).rounded())
        }
    }

    func shown(from visible: [Device]) -> [Device] {
        var base = store.onlyRunning ? visible.filter { $0.isRunning } : visible
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            base = base.filter { d in
                [d.name, d.udid, d.runtime, d.setLabel, d.state, d.statusText].contains { $0.lowercased().contains(q) }
            }
        }
        guard let k = sortKey else { return base }
        return base.sorted { a, b in
            let r = compare(a, b, k)
            if r != .orderedSame { return r == (ascending ? .orderedAscending : .orderedDescending) }
            if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return a.udid < b.udid   // stabile Reihenfolge bei Gleichstand
        }
    }

    var body: some View {
        @Bindable var store = store
        let visible = store.visible
        let shown = shown(from: visible)
        let selected = shown.filter { selection.contains($0.id) }
        let running = visible.filter { $0.isRunning }.count
        let idleClones = visible.filter(Store.isIdleClone).count

        VStack(spacing: 0) {
            HStack(spacing: 14) {
                HeaderStatus(running: running, total: visible.count, hits: query.isEmpty ? nil : shown.count)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search (contains …)", text: $query).textFieldStyle(.plain).frame(width: 190).focused($focus, equals: .search)
                        .onExitCommand { query = ""; focus = .list }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.6)))
                Toggle("Only Running", isOn: $store.onlyRunning)
                Toggle("Preview", isOn: $store.showPreview)
            }.padding(10)
            if !selected.isEmpty {
                HStack(spacing: 10) {
                    Text("\(selected.count) selected").fontWeight(.semibold)
                    Button("■ Stop") { store.bulk("shutdown", selected.filter { $0.state == "Booted" }) }
                        .disabled(!selected.contains { $0.state == "Booted" })
                    Button("▶ Start") { store.bulk("boot", selected.filter { $0.state == "Shutdown" }) }
                        .disabled(!selected.contains { $0.state == "Shutdown" })
                    Button("Delete", role: .destructive) { confirmBulkDelete = true }
                        .disabled(!selected.contains { $0.state == "Shutdown" })
                    Button("Clear Selection") { selection = [] }
                    Spacer()
                }.padding(.horizontal, 12).padding(.vertical, 5).background(.quaternary)
            }
            Divider()
            ProgressBar()
            HStack(spacing: Col.spacing) {
                head("Status", .status, Col.status)
                head("Device", .name, Col.nameMin, min: true)
                head("Runtime", .runtime, Col.runtime)
                head("Set", .set, Col.set)
                head("Created", .created, Col.date)
                head("Last Used", .lastUsed, Col.date)
                head("CPU/Core", .cpu, Col.cpu, .trailing)
                head("CPU Total", .cpuTotal, Col.cpuTotal, .trailing)
                head("RAM", .mem, Col.mem, .trailing)
                Color.clear.frame(width: Col.preview, height: 1)
                Color.clear.frame(width: Col.actions, height: 1)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            .frame(maxWidth: rowFrame.width > 0 ? rowFrame.width : .infinity)     // maxWidth: Fenster bleibt verkleinerbar
            .padding(.leading, rowFrame.width > 0 ? rowFrame.minX : 16)
            .padding(.trailing, rowFrame.width > 0 ? 0 : 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !store.loadedOnce {
                LoadingView()
            } else {
            List(selection: $selection) {
                ForEach(shown) { d in
                    DeviceRow(device: d, preview: store.preview(for: d), busy: store.isBusy(d.udid),
                              act: { store.act($0, d) }, reset: { confirmErase = d }, delete: { confirmDelete = d })
                        .equatable()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            // nur x und Breite zählen, sonst löst jedes Scrollen ein Neuzeichnen aus
                            let row = CGRect(x: frame.minX, y: 0, width: frame.width, height: 0)
                            if row != rowFrame { rowFrame = row }
                        }
                }
            }
            .focused($focus, equals: .list)
            .onAppear { focus = .list }
            .onDeleteCommand {
                if selected.contains(where: { $0.state == "Shutdown" }) { confirmBulkDelete = true }
            }
            .overlay { if shown.isEmpty { emptyState(running: running, total: visible.count) } }
            }
            Divider()
            Footer()
        }
        .environment(\.defaultMinListRowHeight, 22)
        .background(NoInitialFocus())
        .background {
            // Invisible button, only for ⌘F
            Button("Search") { focus = .search }
                .keyboardShortcut("f").opacity(0).accessibilityHidden(true)
        }
        .onChange(of: store.devices) { _, devices in
            let kept = selection.intersection(devices.map(\.udid))
            if kept != selection { selection = kept }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { store.refreshManually() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").help("Refresh (⌘R)")
                Button(role: .destructive) { confirmStopAll = true } label: { Label("Stop All", systemImage: "stop.fill") }
                    .disabled(running == 0)
                Button(role: .destructive) { confirmPurge = true } label: { Label("Delete Test Clones", systemImage: "trash") }
                    .disabled(idleClones == 0)
            }
        }
        .confirmationDialog("Delete selected devices (\(selected.filter { $0.state == "Shutdown" }.count))?", isPresented: $confirmBulkDelete) {
            Button("Delete", role: .destructive) {
                store.bulk("delete", selected.filter { $0.state == "Shutdown" }); selection = []
            }
        } message: {
            if selected.contains(where: { $0.setPath == nil && $0.state == "Shutdown" }) {
                Text("Warning: The selection contains default simulators. Apps and data will be lost.")
            } else {
                Text("Only stopped devices are deleted.")
            }
        }
        .confirmationDialog("Stop all running simulators (\(running))?", isPresented: $confirmStopAll) {
            Button("Stop All", role: .destructive) { store.stopAll() }
        } message: { Text("Running UI tests (xcodebuild) may abort.") }
        .confirmationDialog("Delete stopped test clones from XCTestDevices (\(idleClones))?", isPresented: $confirmPurge) {
            Button("Delete", role: .destructive) { store.deleteIdle() }
        } message: { Text("Only deletes stopped test clones from XCTestDevices. Xcode recreates them as needed.") }
        .confirmationDialog("Delete \(confirmDelete?.name ?? "")?", isPresented: presence($confirmDelete), presenting: confirmDelete) { d in
            Button("Delete", role: .destructive) { store.act("delete", d) }
            Button("Cancel", role: .cancel) {}
        } message: { d in
            if d.setPath == nil {
                Text("Warning: Default simulator. The device and all its apps and data will be permanently removed.")
            } else {
                Text("Test clone from \(d.setLabel). Xcode creates new ones as needed.")
            }
        }
        .confirmationDialog("Reset \(confirmErase?.name ?? "")?", isPresented: presence($confirmErase), presenting: confirmErase) { d in
            Button("Reset", role: .destructive) { store.act("erase", d) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Deletes all data and apps on this simulator.") }
    }
}

// AppKit gäbe sonst beim Öffnen des Fensters dem Suchfeld den Tastaturfokus.
struct NoInitialFocus: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

// Eigene Views, damit häufige Updates (Load, Zeitstempel, Fortschritt) nicht die ganze Liste neu berechnen.
struct HeaderStatus: View {
    @Environment(Store.self) private var store
    let running: Int
    let total: Int
    let hits: Int?

    var body: some View {
        Group {
            if let hits { Text("\(running) active / \(total) total · \(hits) hits") }
            else { Text("\(running) active / \(total) total") }
        }.font(.headline)
        Text("Load \(store.load)").foregroundStyle(.secondary)
    }
}

struct ProgressBar: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 10) {
            ProgressView(value: store.progress ?? 1).frame(maxWidth: 260)
            Text(verbatim: store.progress == nil ? " " : "\(Int((store.progress ?? 0) * 100)) % · \(store.progressText)")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
        }
        .opacity(store.progress == nil ? 0 : 1)
        .padding(.horizontal, 12).padding(.vertical, 4)
    }
}

struct LoadingView: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 10) {
            ProgressView(value: store.progress ?? 0).frame(width: 300)
            Text(verbatim: String(localized: "Loading simulators …") + " " + store.progressText).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Footer: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack {
            Text(store.message).lineLimit(1).foregroundStyle(.secondary).help(store.message)
            Spacer()
            if store.refreshing {
                ProgressView().controlSize(.small)
                Text("Refreshing …").foregroundStyle(.secondary)
            }
            UpdateAge(updated: store.updated)
        }.padding(8).font(.caption)
    }
}

// Nur dieser Text wird sekündlich neu gezeichnet.
struct UpdateAge: View {
    let updated: Date

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale.current; f.timeStyle = .medium; f.dateStyle = .none
        return f
    }()

    var body: some View {
        TimelineView(.periodic(from: updated, by: 1)) { context in
            let s = max(0, Int(context.date.timeIntervalSince(updated).rounded()))
            if s > 10 {     // only report if the scan is stuck
                Text(verbatim: String(localized: "⚠ Data is \(s < 60 ? "\(s)s" : "\(s / 60)min \(s % 60)s") old"))
                    .monospacedDigit().foregroundStyle(.secondary)
                    .help(Self.time.string(from: updated))
            }
        }
    }
}

struct DeviceRow: View, Equatable {
    let device: Device
    let preview: Preview
    let busy: Bool
    let act: (String) -> Void
    let reset: () -> Void
    let delete: () -> Void

    nonisolated static func == (a: DeviceRow, b: DeviceRow) -> Bool {
        a.device == b.device && a.busy == b.busy && same(a.preview, b.preview)
    }

    private nonisolated static func same(_ a: Preview, _ b: Preview) -> Bool {
        switch (a, b) {
        case (.off, .off), (.loading, .loading), (.stale, .stale): return true
        case let (.image(x), .image(y)): return x === y
        default: return false
        }
    }

    private func placeholder(_ help: String) -> some View {
        Image(systemName: "hourglass")
            .foregroundStyle(.secondary)
            .frame(width: 30, height: 24)
            .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(.gray))
            .help(help)
            .accessibilityLabel(help)
    }

    private static func formatter(_ template: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale.current; f.setLocalizedDateFormatFromTemplate(template)
        return f
    }
    private static let sameYear = formatter("ddMMHHmm")
    private static let otherYear = formatter("ddMMyyHHmm")

    private func fmt(_ d: Date?) -> String {
        guard let d else { return "–" }
        return (Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? Self.sameYear : Self.otherYear).string(from: d)
    }

    private func setBadge(_ d: Device) -> some View {
        let std = d.setPath == nil
        let label = std ? Text("★ Default") : Text(verbatim: "⧉ " + d.setLabel)
        return label
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(std ? Color.primary.opacity(0.12) : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(std ? 0 : 0.5), style: StrokeStyle(lineWidth: 1, dash: std ? [] : [3, 2])))
    }

    var body: some View {
        let d = device
        return HStack(spacing: Col.spacing) {
            Text(d.statusText).fontWeight(.semibold).frame(width: Col.status, alignment: .leading)
            // Reicht der Platz nicht für beides, fällt das UDID-Kürzel ganz weg.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Text(d.name).lineLimit(1).help(d.name)
                    Text(String(d.udid.prefix(8))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).help(d.udid)
                }.fixedSize()
                Text(d.name).lineLimit(1).truncationMode(.tail).help(d.name)
            }.frame(minWidth: Col.nameMin, maxWidth: .infinity, alignment: .leading)
            Text(d.runtime).lineLimit(1).frame(width: Col.runtime, alignment: .leading)
            setBadge(d).frame(width: Col.set, alignment: .leading)
            Text(fmt(d.created)).lineLimit(1).minimumScaleFactor(0.8).frame(width: Col.date, alignment: .leading).monospacedDigit()
            Text(fmt(d.lastUsed)).lineLimit(1).minimumScaleFactor(0.8).frame(width: Col.date, alignment: .leading).monospacedDigit()
            Text(d.procs > 0 ? String(format: "%.0f %%", d.cpu) : "–").frame(width: Col.cpu, alignment: .trailing).monospacedDigit()
                .help("Percent of one core (100 percent = one core fully used)")
            Text(d.procs > 0 ? String(format: "%.0f %%", d.cpu / Double(Store.cores)) : "–").frame(width: Col.cpuTotal, alignment: .trailing).monospacedDigit()
                .help("Percent of total CPU (all \(Store.cores) cores = 100 percent)")
            Text(d.procs > 0 ? (d.memMB >= 1024 ? String(format: "%.1f GB", Double(d.memMB) / 1024) : "\(d.memMB) MB") : "–").frame(width: Col.mem, alignment: .trailing).monospacedDigit()
            Group {
                switch preview {
                case .image(let img):
                    Image(nsImage: img).resizable().scaledToFit().frame(height: 24)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary))
                        .help("Preview")
                case .loading: placeholder(String(localized: "Preview loading"))
                case .stale: placeholder(String(localized: "Preview outdated"))
                case .off: Color.clear
                }
            }.frame(width: Col.preview, height: 24)
            HStack(spacing: 5) {
                if d.state == "Booted" {
                    Button("■ Stop") { act("shutdown") }
                    if d.setPath == nil { Button("Window") { act("open") } }
                } else if d.state == "Shutdown" {
                    Button("▶ Start") { act("boot") }
                    Button("Reset") { reset() }
                    Button("Delete", role: .destructive) { delete() }
                }
            }.controlSize(.small).fixedSize().frame(width: Col.actions, alignment: .trailing).disabled(busy)
        }
        .padding(.vertical, 0)
        .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
        .contextMenu {
            Button("Copy UDID") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.udid, forType: .string) }
        }
    }
}
