import SwiftUI

@main
struct SimHubApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup("SimHub") {
            ContentView().environmentObject(store)
                .frame(minWidth: 1230, minHeight: 400)
                .onAppear { store.start() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var confirmStopAll = false
    @State private var confirmDelete: Device?
    @State private var confirmErase: Device?
    @State private var confirmPurge = false
    @State private var selection = Set<String>()
    @State private var query = ""
    @State private var confirmBulkDelete = false
    enum SortKey { case status, name, runtime, set, created, lastUsed, cpu, mem }
    @State private var sortKey: SortKey? = nil
    @State private var ascending = true

    func head(_ title: String, _ key: SortKey, _ w: CGFloat, _ al: Alignment = .leading, min: Bool = false) -> some View {
        Button {
            if sortKey == key { ascending.toggle() } else { sortKey = key; ascending = true }
        } label: {
            Text(title + (sortKey == key ? (ascending ? " ▲" : " ▼") : ""))
                .frame(minWidth: min ? w : w, maxWidth: min ? nil : w, alignment: al)
                .contentShape(Rectangle())   // ganze Spaltenbreite klickbar
        }.buttonStyle(.plain)
    }

    func less(_ a: Device, _ b: Device, _ k: SortKey) -> Bool {
        let order = ["Booted": 0, "Booting": 1, "Shutting Down": 2, "Shutdown": 3]
        switch k {
        case .status: return (order[a.state] ?? 9) < (order[b.state] ?? 9)
        case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
        case .runtime: return a.runtime.localizedStandardCompare(b.runtime) == .orderedAscending
        case .set: return a.setLabel < b.setLabel
        case .created: return (a.created ?? .distantPast) < (b.created ?? .distantPast)
        case .lastUsed: return (a.lastUsed ?? .distantPast) < (b.lastUsed ?? .distantPast)
        case .cpu: return a.cpu < b.cpu
        case .mem: return a.memMB < b.memMB
        }
    }

    var shown: [Device] {
        var base = store.onlyRunning ? store.visible.filter { $0.isRunning } : store.visible
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            base = base.filter { d in
                [d.name, d.udid, d.runtime, d.setLabel, d.state, d.statusText].contains { $0.lowercased().contains(q) }
            }
        }
        guard let k = sortKey else { return base }
        return base.sorted { a, b in
            if less(a, b, k) != less(b, a, k) { return ascending ? less(a, b, k) : less(b, a, k) }
            if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return a.udid < b.udid   // stabile Reihenfolge bei Gleichstand
        }
    }
    var selected: [Device] { store.visible.filter { selection.contains($0.id) } }
    var running: Int { store.visible.filter { $0.isRunning }.count }
    var idleClones: Int { store.visible.filter { $0.setPath != nil && !$0.isRunning }.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("\(running) aktiv / \(store.visible.count) gesamt" + (query.isEmpty ? "" : " · \(shown.count) Treffer")).font(.headline)
                Text("Load \(store.load)").foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Suchen (enthält …)", text: $query).textFieldStyle(.plain).frame(width: 190)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.6)))
                Toggle("Nur laufende", isOn: $store.onlyRunning)
                Toggle("Vorschau", isOn: $store.showPreview)
            }.padding(10)
            if !selection.isEmpty {
                HStack(spacing: 10) {
                    Text("\(selected.count) ausgewählt").fontWeight(.semibold)
                    Button("■ Stop") { store.bulk("shutdown", selected.filter { $0.state == "Booted" }) }
                        .disabled(!selected.contains { $0.state == "Booted" })
                    Button("▶ Start") { store.bulk("boot", selected.filter { $0.state == "Shutdown" }) }
                        .disabled(!selected.contains { $0.state == "Shutdown" })
                    Button("Löschen", role: .destructive) { confirmBulkDelete = true }
                        .disabled(!selected.contains { $0.state == "Shutdown" })
                    Button("Auswahl aufheben") { selection = [] }
                    Spacer()
                }.padding(.horizontal, 12).padding(.vertical, 5).background(.quaternary)
            }
            Divider()
            HStack(spacing: 10) {
                ProgressView(value: store.progress ?? 1).frame(maxWidth: 260)
                Text(store.progress == nil ? " " : "\(Int((store.progress ?? 0) * 100)) % · \(store.progressText)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            .opacity(store.progress == nil ? 0 : 1)
            .padding(.horizontal, 12).padding(.vertical, 4)
            HStack(spacing: 12) {
                head("Status", .status, 90)
                head("Gerät", .name, 260, min: true)
                head("Runtime", .runtime, 90)
                head("Set", .set, 130)
                head("Erstellt", .created, 95)
                head("Zuletzt benutzt", .lastUsed, 95)
                head("CPU/Kern", .cpu, 70, .trailing)
                head("CPU gesamt", .cpu, 80, .trailing)
                head("RAM", .mem, 75, .trailing)
                Spacer()
            }.font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 4)
            if !store.loadedOnce {
                VStack(spacing: 10) {
                    ProgressView(value: store.progress ?? 0).frame(width: 300)
                    Text("Lade Simulatoren … \(store.progressText)").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            List(selection: $selection) {
                ForEach(shown) { d in row(d) }
            }
            }
            Divider()
            HStack {
                Text(store.message).lineLimit(1).foregroundStyle(.secondary)
                Spacer()
                if store.refreshing && store.progress == nil || (store.refreshing && store.loadedOnce) {
                    ProgressView().controlSize(.small)
                    Text("Aktualisiere …").foregroundStyle(.secondary)
                }
                Text("Stand \(store.updated.formatted(date: .omitted, time: .standard))").foregroundStyle(.secondary)
            }.padding(8).font(.caption)
        }
        .environment(\.defaultMinListRowHeight, 22)
        .toolbar {
            ToolbarItemGroup {
                Button { store.refresh() } label: { Label("Aktualisieren", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { confirmStopAll = true } label: { Label("Alle stoppen", systemImage: "stop.fill") }
                    .disabled(running == 0)
                Button(role: .destructive) { confirmPurge = true } label: { Label("Test-Klone löschen", systemImage: "trash") }
                    .disabled(idleClones == 0)
            }
        }
        .confirmationDialog("\(selected.filter { $0.state == "Shutdown" }.count) ausgewählte Geräte löschen?", isPresented: $confirmBulkDelete) {
            Button("Löschen", role: .destructive) {
                store.bulk("delete", selected.filter { $0.state == "Shutdown" }); selection = []
            }
        } message: {
            Text(selected.contains { $0.setPath == nil && $0.state == "Shutdown" }
                 ? "Achtung: Die Auswahl enthält Standard-Simulatoren. Apps und Daten gehen verloren."
                 : "Nur gestoppte Geräte werden gelöscht.")
        }
        .confirmationDialog("Alle \(running) laufenden Simulatoren stoppen?", isPresented: $confirmStopAll) {
            Button("Alle stoppen", role: .destructive) { store.stopAll() }
        } message: { Text("Laufende UI-Tests (xcodebuild) können dadurch abbrechen.") }
        .confirmationDialog("\(idleClones) gestoppte Test-Klone löschen?", isPresented: $confirmPurge) {
            Button("Löschen", role: .destructive) { store.deleteIdle("XCTestDevices") }
        } message: { Text("Nur gestoppte Geräte außerhalb des Standard-Sets. Xcode legt sie bei Bedarf neu an.") }
        .confirmationDialog("\(confirmDelete?.name ?? "") löschen?", isPresented: .constant(confirmDelete != nil)) {
            Button("Löschen", role: .destructive) { if let d = confirmDelete { store.act("delete", d) }; confirmDelete = nil }
            Button("Abbrechen", role: .cancel) { confirmDelete = nil }
        } message: {
            Text(confirmDelete?.setPath == nil
                 ? "Achtung: Standard-Simulator. Das Gerät samt allen Apps und Daten wird endgültig entfernt."
                 : "Test-Klon aus \(confirmDelete?.setLabel ?? ""). Xcode legt bei Bedarf neue an.")
        }
        .confirmationDialog("\(confirmErase?.name ?? "") zurücksetzen?", isPresented: .constant(confirmErase != nil)) {
            Button("Zurücksetzen", role: .destructive) { if let d = confirmErase { store.act("erase", d) }; confirmErase = nil }
            Button("Abbrechen", role: .cancel) { confirmErase = nil }
        } message: { Text("Löscht alle Daten und Apps auf diesem Simulator.") }
    }

    func fmt(_ d: Date?) -> String {
        guard let d else { return "–" }
        let f = DateFormatter(); f.locale = Locale(identifier: "de_DE")
        f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "dd.MM. HH:mm" : "dd.MM.yy HH:mm"
        return f.string(from: d)
    }

    func setBadge(_ d: Device) -> some View {
        let std = d.setPath == nil
        return Text(std ? "★ Standard" : "⧉ " + d.setLabel)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(std ? Color.primary.opacity(0.12) : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(std ? 0 : 0.5), style: StrokeStyle(lineWidth: 1, dash: std ? [] : [3, 2])))
    }

    func row(_ d: Device) -> some View {
        HStack(spacing: 12) {
            Text(d.statusText).fontWeight(.semibold).frame(width: 90, alignment: .leading)
            HStack(spacing: 6) {
                Text(d.name).lineLimit(1)
                Text(String(d.udid.prefix(8))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .help(d.udid).textSelection(.enabled)
            }.frame(minWidth: 260, alignment: .leading)
            Text(d.runtime).lineLimit(1).frame(width: 90, alignment: .leading)
            setBadge(d).frame(width: 130, alignment: .leading)
            Text(fmt(d.created)).frame(width: 95, alignment: .leading).monospacedDigit()
            Text(fmt(d.lastUsed)).frame(width: 95, alignment: .leading).monospacedDigit()
            Text(d.procs > 0 ? String(format: "%.0f %%", d.cpu) : "–").frame(width: 70, alignment: .trailing).monospacedDigit()
                .help("Prozent eines Kerns (100 % = 1 Kern voll ausgelastet)")
            Text(d.procs > 0 ? String(format: "%.0f %%", d.cpu / Double(ProcessInfo.processInfo.activeProcessorCount)) : "–").frame(width: 80, alignment: .trailing).monospacedDigit()
                .help("Prozent der gesamten CPU (alle \(ProcessInfo.processInfo.activeProcessorCount) Kerne = 100 %)")
            Text(d.procs > 0 ? (d.memMB >= 1024 ? String(format: "%.1f GB", Double(d.memMB) / 1024) : "\(d.memMB) MB") : "–").frame(width: 75, alignment: .trailing).monospacedDigit()
            Group {
                if let img = store.shots[d.udid] {
                    Image(nsImage: img).resizable().scaledToFit().frame(height: 24)
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.secondary))
                        .help("Vorschau")
                } else { Color.clear }
            }.frame(width: 30, height: 24)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if d.state == "Booted" {
                    Button("■ Stop") { store.act("shutdown", d) }
                    if d.setPath == nil { Button("Fenster") { store.act("open", d) } }
                } else if d.state == "Shutdown" {
                    Button("▶ Start") { store.act("boot", d) }
                }
                Button("Reset") { confirmErase = d }.disabled(d.state != "Shutdown")
                Button("Löschen", role: .destructive) { confirmDelete = d }.disabled(d.state != "Shutdown")
            }.controlSize(.small).fixedSize().layoutPriority(2)
        }
        .padding(.vertical, 0)
        .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
        .contextMenu {
            Button("UDID kopieren") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.udid, forType: .string) }
        }
    }
}
