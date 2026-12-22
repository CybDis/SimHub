import Foundation
import AppKit

struct Device: Identifiable, Hashable {
    var id: String { udid }
    let udid: String
    let name: String
    let state: String
    let runtime: String
    let setLabel: String
    let setPath: String?      // nil = Standard-Set
    let cpu: Double
    let memMB: Int
    let procs: Int
    let created: Date?
    let lastUsed: Date?

    var isRunning: Bool { state != "Shutdown" }
    var statusText: String {
        switch state {
        case "Booted": return "● Läuft"
        case "Booting": return "◐ Startet"
        case "Shutting Down": return "◑ Stoppt"
        default: return "○ Aus"
        }
    }
}

enum Sh {
    static func run(_ args: [String]) -> (code: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o; p.standardError = e
        do { try p.run() } catch { return (127, "", error.localizedDescription) }
        var errData = Data()
        let g = DispatchGroup(); g.enter()
        DispatchQueue.global().async { errData = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        let outData = o.fileHandleForReading.readDataToEndOfFile()
        g.wait(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }

    static func simctl(_ set: String?, _ args: [String]) -> (code: Int32, out: String, err: String) {
        var a = ["xcrun", "simctl"]
        if let s = set { a += ["--set", s] }
        return run(a + args)
    }
}

private struct SimList: Decodable {
    struct D: Decodable { let udid: String; let name: String; let state: String; let isAvailable: Bool? }
    let devices: [String: [D]]
}

enum Scanner {
    static let uuid = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
    static let udidRE = try! NSRegularExpression(pattern: uuid)
    static let setRE = try! NSRegularExpression(pattern: "(/[^ ]*?)/\(uuid)/data")
    static let home = NSHomeDirectory()
    static var defaultDevices: String { URL(fileURLWithPath: home + "/Library/Developer/CoreSimulator/Devices").resolvingSymlinksInPath().path }

    static func matches(_ re: NSRegularExpression, _ s: String, group: Int = 0) -> [String] {
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: group)) }
    }

    struct Proc { let pid: Int; let ppid: Int; let cpu: Double; let rss: Int; let args: String }

    static func processes() -> [Proc] {
        let r = Sh.run(["ps", "-Ao", "pid=,ppid=,pcpu=,rss=,args="])
        return r.out.split(separator: "\n").compactMap { line in
            let p = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard p.count == 5, let pid = Int(p[0]), let pp = Int(p[1]), let c = Double(p[2]), let m = Int(p[3]) else { return nil }
            return Proc(pid: pid, ppid: pp, cpu: c, rss: m, args: String(p[4]))
        }
    }

    static func scan(extraSets: [String], progress: (Double, String) -> Void = { _, _ in }) -> [Device] {
        progress(0.02, "Lese Prozesse …")
        let procs = processes()
        progress(0.1, "Prozesse gelesen")
        var sets: [(label: String, path: String?)] = [("Standard", nil)]
        var seen = Set<String>([defaultDevices])
        var cands = [home + "/Library/Developer/XCTestDevices"] + extraSets
        for p in procs { cands += matches(setRE, p.args, group: 1) }
        for c in cands {
            let real = URL(fileURLWithPath: c).resolvingSymlinksInPath().path
            if FileManager.default.fileExists(atPath: real), seen.insert(real).inserted {
                sets.append((URL(fileURLWithPath: real).lastPathComponent, real))
            }
        }
        // Ressourcen je Gerät: nur Prozesse unterhalb des launchd_sim dieses Geräts
        // (nicht jeder Prozess, der die UDID bloß in der Kommandozeile erwähnt, z. B. xcodebuild).
        var children: [Int: [Proc]] = [:]
        for p in procs { children[p.ppid, default: []].append(p) }
        var res: [String: (cpu: Double, rss: Int, n: Int)] = [:]
        for root in procs where root.args.contains("launchd_sim") {
            guard let u = matches(udidRE, root.args).first else { continue }
            var r = (cpu: root.cpu, rss: root.rss, n: 1)
            var stack = children[root.pid] ?? []
            while let p = stack.popLast() {
                r.cpu += p.cpu; r.rss += p.rss; r.n += 1
                stack += children[p.pid] ?? []
            }
            res[u] = r
        }
        var out: [Device] = []
        for (i, s) in sets.enumerated() {
            progress(0.1 + 0.6 * Double(i) / Double(sets.count), "Lese Set „\(s.label)“ …")
            let r = Sh.simctl(s.path, ["list", "devices", "-j"])
            guard r.code == 0, let list = try? JSONDecoder().decode(SimList.self, from: Data(r.out.utf8)) else { continue }
            for (rt, devs) in list.devices {
                let parts = (rt.split(separator: ".").last.map(String.init) ?? rt).split(separator: "-")
                let rtName = parts.isEmpty ? rt : parts[0] + " " + parts.dropFirst().joined(separator: ".")
                for d in devs where d.isAvailable ?? true {
                    let u = res[d.udid] ?? (0, 0, 0)
                    let info = dates(set: s.path, udid: d.udid)
                    out.append(Device(udid: d.udid, name: d.name, state: d.state, runtime: rtName,
                                      setLabel: s.label, setPath: s.path,
                                      cpu: u.cpu, memMB: u.rss / 1024, procs: u.n,
                                      created: info.created, lastUsed: info.lastUsed))
                }
            }
        }
        let order = ["Booted": 0, "Booting": 1, "Shutting Down": 2, "Shutdown": 3]
        return out.sorted {
            let a = order[$0.state] ?? 9, b = order[$1.state] ?? 9
            if a != b { return a < b }
            if $0.setLabel != $1.setLabel { return $0.setLabel < $1.setLabel }
            if $0.runtime != $1.runtime { return $0.runtime < $1.runtime }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.udid < $1.udid
        }
    }

    static func dates(set: String?, udid: String) -> (created: Date?, lastUsed: Date?) {
        let dir = (set ?? home + "/Library/Developer/CoreSimulator/Devices") + "/" + udid
        let created = (try? FileManager.default.attributesOfItem(atPath: dir))?[.creationDate] as? Date
        var used: Date?
        if let data = FileManager.default.contents(atPath: dir + "/device.plist"),
           let pl = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            used = pl["lastUsedAt"] as? Date
        }
        return (created, used)
    }

    static func screenshot(_ d: Device) -> NSImage? {
        let f = NSTemporaryDirectory() + "simhub-\(d.udid).png"
        defer { try? FileManager.default.removeItem(atPath: f) }
        guard Sh.simctl(d.setPath, ["io", d.udid, "screenshot", "--type=png", f]).code == 0 else { return nil }
        return NSImage(contentsOfFile: f)
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var devices: [Device] = []
    @Published var shots: [String: NSImage] = [:]
    @Published var message = ""
    @Published var load = ""
    @Published var updated = Date()
    @Published var onlyRunning = false
    @Published var showPreview = true
    @Published var busy = false
    @Published var progress: Double? = nil      // nil = nichts aktiv
    @Published var progressText = ""
    @Published var loadedOnce = false
    @Published var refreshing = false
    @Published var hidden: Set<String> = []   // gerade gelöschte Geräte: sofort ausblenden
    private var pending = 0
    var visible: [Device] { devices.filter { !hidden.contains($0.udid) } }
    private var timer: Timer?

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func report(_ v: Double?, _ t: String = "") {
        progress = v; if !t.isEmpty { progressText = t }
    }

    private var scanning = false
    func refresh() {
        guard !scanning else { return }
        scanning = true
        refreshing = true
        if !busy && !loadedOnce { report(0, "Starte …") }
        let preview = showPreview
        Task.detached { [weak self] in
            let rep: @Sendable (Double, String) -> Void = { v, t in
                DispatchQueue.main.async { guard let self, !self.busy, !self.loadedOnce else { return }; self.report(v, t) }
            }
            let devs = Scanner.scan(extraSets: [], progress: rep)
            var imgs: [String: NSImage] = [:]
            let booted = devs.filter { $0.state == "Booted" }
            if preview {
                for (i, d) in booted.enumerated() {
                    rep(0.7 + 0.3 * Double(i) / Double(max(booted.count, 1)), "Vorschau \(d.name) …")
                    if let img = Scanner.screenshot(d) { imgs[d.udid] = img }
                }
            }
            var l = [Double](repeating: 0, count: 3); getloadavg(&l, 3)
            let ls = String(format: "%.1f / %.1f / %.1f", l[0], l[1], l[2])
            await MainActor.run {
                guard let self else { return }
                self.devices = devs; self.shots = imgs; self.load = ls
                self.updated = Date(); self.scanning = false; self.loadedOnce = true; self.refreshing = false
                if !self.busy { self.report(nil) }
            }
        }
    }

    func act(_ action: String, _ d: Device) {
        perform("\(action) \(d.name)", hide: action == "delete" ? [d.udid] : []) { _ in
            if action == "open" {
                return Sh.run(["open", "-a", "Simulator", "--args", "-CurrentDeviceUDID", d.udid])
            }
            return Sh.simctl(d.setPath, [action, d.udid])
        }
    }

    func bulk(_ action: String, _ devs: [Device]) {
        let hide: Set<String> = action == "delete" ? Set(devs.map(\.udid)) : []
        let label = ["shutdown": "stoppen", "boot": "starten", "delete": "löschen"][action] ?? action
        perform("\(devs.count) Geräte \(label)", hide: hide) { rep in
            var fail = 0
            for (i, d) in devs.enumerated() {
                rep(Double(i) / Double(max(devs.count, 1)), "\(d.name) (\(i + 1)/\(devs.count))")
                let r = Sh.simctl(d.setPath, [action, d.udid])
                if !(r.code == 0 || r.code == 149 || r.code == 164) { fail += 1 }
            }
            return (Int32(fail), "", "\(fail) fehlgeschlagen")
        }
    }

    func stopAll() {
        let running = visible.filter { $0.isRunning }
        perform("\(running.count) Geräte stoppen") { rep in
            var fail = 0
            for (i, d) in running.enumerated() {
                rep(Double(i) / Double(max(running.count, 1)), "Stoppe \(d.name) (\(i + 1)/\(running.count))")
                let r = Sh.simctl(d.setPath, ["shutdown", d.udid]); if r.code != 0 && r.code != 149 { fail += 1 }
            }
            return (Int32(fail), "", "\(fail) fehlgeschlagen")
        }
    }

    func deleteIdle(_ set: String) {
        let victims = visible.filter { $0.setLabel == set && !$0.isRunning && $0.setPath != nil }
        perform("\(victims.count) Klone löschen", hide: Set(victims.map(\.udid))) { rep in
            var fail = 0
            for (i, d) in victims.enumerated() {
                rep(Double(i) / Double(max(victims.count, 1)), "Lösche \(d.name) (\(i + 1)/\(victims.count))")
                if Sh.simctl(d.setPath, ["delete", d.udid]).code != 0 { fail += 1 }
            }
            return (Int32(fail), "", "\(fail) fehlgeschlagen")
        }
    }

    private func perform(_ l: String, hide: Set<String> = [], _ work: @escaping @Sendable (@Sendable (Double, String) -> Void) -> (code: Int32, out: String, err: String)) {
        pending += 1; busy = true; hidden.formUnion(hide)
        message = "\(l) …"; report(0, l)
        Task.detached { [weak self] in
            let rep: @Sendable (Double, String) -> Void = { v, t in
                DispatchQueue.main.async { self?.report(v, t) }
            }
            let r = work(rep)
            await MainActor.run {
                guard let self else { return }
                self.pending -= 1; self.busy = self.pending > 0
                let ok = r.code == 0 || r.code == 149 || r.code == 164
                self.message = ok ? "✓ \(l)" : "✗ \(l): \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))"
                if ok { self.devices.removeAll { hide.contains($0.udid) } }
                self.hidden.subtract(hide)   // bei Fehler erscheinen die Zeilen wieder
                self.report(self.busy ? 0.5 : 1, "Fertig")
                self.refresh()
            }
        }
    }
}
