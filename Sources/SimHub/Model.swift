import Foundation
import AppKit
import ImageIO
import Observation

struct Device: Identifiable, Hashable {
    var id: String { udid }
    let udid: String
    let name: String
    var state: String
    let runtime: String
    let setLabel: String
    let setPath: String?      // nil = default set
    let cpu: Double
    let memMB: Int
    let procs: Int
    let created: Date?
    let lastUsed: Date?

    static let stateOrder = ["Booted": 0, "Booting": 1, "Shutting Down": 2, "Shutdown": 3]
    var isRunning: Bool { state != "Shutdown" }
    var statusText: String {
        switch state {
        case "Booted": return String(localized: "● Running")
        case "Booting": return String(localized: "◐ Booting")
        case "Shutting Down": return String(localized: "◑ Shutting Down")
        default: return String(localized: "○ Off")
        }
    }
}

enum Sh {
    // Liest beide Pipes per poll() im aufrufenden Thread: nach Timeout bleibt nichts hängen,
    // auch wenn Kindprozesse die Pipes offen halten.
    static func run(_ args: [String], timeout: TimeInterval = 60) -> (code: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        let o = Pipe(), e = Pipe()
        p.standardOutput = o; p.standardError = e
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return (127, "", error.localizedDescription) }
        let handles = [o.fileHandleForReading, e.fileHandleForReading]
        defer { for h in handles { try? h.close() } }
        var fds = handles.map { pollfd(fd: $0.fileDescriptor, events: Int16(POLLIN), revents: 0) }
        var data = [Data(), Data()]
        var buf = [UInt8](repeating: 0, count: 65536)
        func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }
        var killAt = now() + timeout
        var giveUpAt = TimeInterval.infinity
        var terminated = false, running = true, timedOut = false
        while running || fds.contains(where: { $0.fd >= 0 }) {
            if running && exited.wait(timeout: .now()) == .success {
                running = false
                giveUpAt = min(giveUpAt, now() + 2)     // Restausgabe abholen
            }
            if running && now() >= killAt {
                if terminated { kill(p.processIdentifier, SIGKILL); killAt = .infinity }
                else { p.terminate(); terminated = true; timedOut = true; killAt = now() + 2; giveUpAt = now() + 6 }
            }
            if now() >= giveUpAt { break }
            // fd < 0 wird von poll() ignoriert; dann dient der Aufruf nur als kurze Pause.
            if poll(&fds, nfds_t(fds.count), fds.contains { $0.fd >= 0 } ? 100 : 10) <= 0 { continue }
            for i in fds.indices where fds[i].fd >= 0 && fds[i].revents != 0 {
                let n = read(fds[i].fd, &buf, buf.count)
                if n > 0 { data[i].append(contentsOf: buf[0..<n]) }
                else if n == 0 || (errno != EINTR && errno != EAGAIN) { fds[i].fd = -1 }
            }
        }
        if timedOut { return (124, "", String(localized: "Timed out after \(Int(timeout)) s")) }
        guard !running, fds.allSatisfy({ $0.fd < 0 }) else { return (124, "", String(localized: "Output incomplete")) }
        return (p.terminationStatus, String(decoding: data[0], as: UTF8.self), String(decoding: data[1], as: UTF8.self))
    }

    // Für boot/shutdown/erase/delete: unter Last langsam, ein Abbruch mittendrin ist riskant.
    static let actionTimeout: TimeInterval = 600

    static func simctl(_ set: String?, _ args: [String], timeout: TimeInterval = 60) -> (code: Int32, out: String, err: String) {
        var a = ["xcrun", "simctl"]
        if let s = set { a += ["--set", s] }
        return run(a + args, timeout: timeout)
    }
}

private struct SimList: Decodable {
    struct D: Decodable { let udid: String; let name: String; let state: String; let isAvailable: Bool? }
    let devices: [String: [D]]
}

enum Scanner {
    // scan() samt seiner statischen Caches läuft ausschließlich auf dieser seriellen Queue.
    static let queue = DispatchQueue(label: "local.simhub.scan", qos: .userInitiated)
    static let uuid = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
    static let udidRE = try! NSRegularExpression(pattern: uuid)
    static let setRE = try! NSRegularExpression(pattern: "(/[^ ]*?)/\(uuid)/data")
    static let home = NSHomeDirectory()
    static let xctestDevices = URL(fileURLWithPath: home + "/Library/Developer/XCTestDevices").resolvingSymlinksInPath().path
    static var defaultDevices: String { URL(fileURLWithPath: home + "/Library/Developer/CoreSimulator/Devices").resolvingSymlinksInPath().path }

    static func matches(_ re: NSRegularExpression, _ s: String, group: Int = 0) -> [String] {
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: group)) }
    }

    struct Proc { let pid: Int; let ppid: Int; let comm: String; var args: String = "" }

    // libproc statt `ps`: deutlich schneller (ps brauchte unter Last >90 s) und liefert
    // den echten physischen Speicherverbrauch (footprint) statt der doppelt zählenden RSS.
    nonisolated(unsafe) static var prevCPU: [Int: UInt64] = [:]
    nonisolated(unsafe) static var prevWall: UInt64 = 0
    static let timebase: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    static func processes() -> [Proc] {
        let cap = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: cap)
        let n = Int(proc_listallpids(&pids, Int32(cap * MemoryLayout<pid_t>.size)))
        var out: [Proc] = []
        for pid in pids.prefix(max(n, 0)) where pid > 0 {
            var info = proc_bsdinfo()
            let sz = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sz) == sz else { continue }
            let comm = withUnsafePointer(to: info.pbi_comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) }
            }
            var p = Proc(pid: Int(pid), ppid: Int(info.pbi_ppid), comm: comm)
            if comm.hasPrefix("launchd_sim") { p.args = procArgs(pid) }
            out.append(p)
        }
        return out
    }

    static func procArgs(_ pid: pid_t) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buf.prefix(size).map { $0 == 0 ? 32 : $0 }, as: UTF8.self)
    }

    static func usage(_ pid: Int) -> (cpuNs: UInt64, footprint: UInt64)? {
        var ru = rusage_info_current()
        let ok = withUnsafeMutablePointer(to: &ru) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid_t(pid), RUSAGE_INFO_CURRENT, $0) }
        }
        guard ok == 0 else { return nil }
        let t = (ru.ri_user_time + ru.ri_system_time) * UInt64(timebase.numer) / UInt64(timebase.denom)
        return (t, ru.ri_phys_footprint)
    }

    // Zweistufig: Prozessliste + CPU laufen immer (billig). Der teure Teil (simctl je Set, stat) nur bei
    // full, geänderter Menge der launchd_sim-Prozesse, Zwischenzuständen oder nach höchstens 60 s.
    nonisolated(unsafe) private static var lastFull: [Device] = []
    nonisolated(unsafe) private static var lastSignature: Set<String> = []
    nonisolated(unsafe) private static var lastFullAt: UInt64 = 0

    static func scan(extraSets: [String], full: Bool = true, progress: @Sendable (Double, String) -> Void = { _, _ in }) -> [Device] {
        progress(0.02, String(localized: "Reading processes …"))
        let procs = processes()
        progress(0.1, String(localized: "Processes read"))
        let signature = Set(procs.filter { $0.comm.hasPrefix("launchd_sim") }.map { "\($0.pid):\(matches(udidRE, $0.args).first ?? "")" })
        let now = DispatchTime.now().uptimeNanoseconds
        let cheap = !full && !lastFull.isEmpty && signature == lastSignature
            && now - lastFullAt < 60_000_000_000
            && !lastFull.contains { $0.state == "Booting" || $0.state == "Shutting Down" }
        // Ressourcen je Gerät: alle Prozesse unterhalb des launchd_sim dieses Geräts
        // (nicht Prozesse, die die UDID nur erwähnen, z. B. xcodebuild -destination).
        var children: [Int: [Int]] = [:]
        for p in procs { children[p.ppid, default: []].append(p.pid) }
        let wall = DispatchTime.now().uptimeNanoseconds
        let dt = prevWall == 0 ? 0 : Double(wall - prevWall)
        var newPrev: [Int: UInt64] = [:]
        var res: [String: (cpu: Double, rss: Int, n: Int)] = [:]
        for root in procs where root.comm.hasPrefix("launchd_sim") {
            guard let u = matches(udidRE, root.args).first else { continue }
            var cpu = 0.0, mem: UInt64 = 0, n = 0
            var stack = [root.pid]
            while let pid = stack.popLast() {
                n += 1
                if let us = usage(pid) {
                    mem += us.footprint
                    newPrev[pid] = us.cpuNs
                    if dt > 0, let prev = prevCPU[pid], us.cpuNs >= prev { cpu += Double(us.cpuNs - prev) / dt * 100 }
                }
                stack += children[pid] ?? []
            }
            res[u] = (cpu, Int(mem / 1024), n)   // rss-Feld = KB
        }
        prevCPU = newPrev; prevWall = wall
        if cheap {
            // Nur CPU/Speicher der bekannten Geräte erneuern.
            lastFull = lastFull.map { d in
                let u = res[d.udid] ?? (0, 0, 0)
                return Device(udid: d.udid, name: d.name, state: d.state, runtime: d.runtime, setLabel: d.setLabel,
                              setPath: d.setPath, cpu: u.cpu, memMB: u.rss / 1024, procs: u.n,
                              created: d.created, lastUsed: d.lastUsed)
            }
            return lastFull
        }
        var sets: [(label: String, path: String?)] = [(String(localized: "Default"), nil)]
        var seen = Set<String>([defaultDevices])
        var cands = [xctestDevices] + extraSets
        for p in procs { cands += matches(setRE, p.args, group: 1) }
        for c in cands {
            let real = URL(fileURLWithPath: c).resolvingSymlinksInPath().path
            if FileManager.default.fileExists(atPath: real), seen.insert(real).inserted {
                sets.append((URL(fileURLWithPath: real).lastPathComponent, real))
            }
        }
        var out: [Device] = []
        for (i, s) in sets.enumerated() {
            progress(0.1 + 0.9 * Double(i) / Double(sets.count), String(localized: "Reading set “\(s.label)” …"))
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
        // Bewusst ohne Status: Zeilen sollen bei Start/Stop nicht springen.
        let sorted = out.sorted {
            if $0.setLabel != $1.setLabel { return $0.setLabel < $1.setLabel }
            if $0.runtime != $1.runtime { return $0.runtime < $1.runtime }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.udid < $1.udid
        }
        // Ein Scan mit fehlgeschlagenem simctl (leere Liste) gilt nicht als vollständig.
        lastFull = sorted; lastSignature = signature; lastFullAt = now
        return sorted
    }

    private nonisolated(unsafe) static var createdCache: [String: Date] = [:]
    private nonisolated(unsafe) static var usedCache: [String: (modified: Date, used: Date?)] = [:]

    static func dates(set: String?, udid: String) -> (created: Date?, lastUsed: Date?) {
        let dir = (set ?? home + "/Library/Developer/CoreSimulator/Devices") + "/" + udid
        let created = createdCache[udid] ?? (try? FileManager.default.attributesOfItem(atPath: dir))?[.creationDate] as? Date
        createdCache[udid] = created
        let plist = dir + "/device.plist"
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: plist))?[.modificationDate] as? Date else { return (created, nil) }
        if let c = usedCache[udid], c.modified == modified { return (created, c.used) }
        guard let data = FileManager.default.contents(atPath: plist),
              let pl = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return (created, nil) }
        let used = pl["lastUsedAt"] as? Date
        usedCache[udid] = (modified, used)
        return (created, used)
    }

    static func screenshot(_ d: Device) -> CGImage? {
        let f = NSTemporaryDirectory() + "simhub-\(d.udid).png"
        defer { try? FileManager.default.removeItem(atPath: f) }
        guard Sh.simctl(d.setPath, ["io", d.udid, "screenshot", "--type=png", f], timeout: 10).code == 0,
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: f) as CFURL, nil) else { return nil }
        // Sofort dekodieren: die Datei wird gleich gelöscht und der Main-Thread soll nichts nachladen.
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}

enum Preview {
    case off, loading, stale, image(NSImage)
}

struct Shot {
    let image: NSImage
    let taken: Date
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = true
    var value: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

private struct Callbacks: Sendable {
    let progress: @Sendable (Double, String) -> Void
    let done: @Sendable (_ udid: String, _ ok: Bool) -> Void
}

private final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var failed: [(name: String, err: String)] = []
    var failures: [(name: String, err: String)] { lock.withLock { failed } }

    // then läuft unter dem Lock, damit der Fortschritt nie rückwärts springt.
    func add(failed failure: (name: String, err: String)?, then: (Int) -> Void) {
        lock.withLock {
            count += 1
            if let failure { failed.append(failure) }
            then(count)
        }
    }
}

@MainActor
@Observable
final class Store {
    var devices: [Device] = [] { didSet { updateSummary() } }
    @ObservationIgnored weak var window: NSWindow?     // vom AppDelegate gesetzt
    // Für die Menüleiste: wird nur bei Änderung zugewiesen (CPU auf ganze % gerundet).
    struct Summary: Equatable { var running = 0, booting = 0, cpu = 0 }
    private(set) var summary = Summary()
    var shots: [String: Shot] = [:]
    var staleShots: Set<String> = []    // Vorschauen älter als 45 s
    var message = ""
    var load = ""
    var updated = Date()
    var onlyRunning = UserDefaults.standard.bool(forKey: "onlyRunning") {
        didSet { UserDefaults.standard.set(onlyRunning, forKey: "onlyRunning") }
    }
    var showPreview = UserDefaults.standard.object(forKey: "showPreview") as? Bool ?? true {
        didSet {
            guard showPreview != oldValue else { return }
            UserDefaults.standard.set(showPreview, forKey: "showPreview")
            shotGeneration += 1
            lastShot = .distantPast
            if showPreview { tried = []; fetchShots() } else { shots = [:]; staleShots = [] }
        }
    }
    @ObservationIgnored private var shooting = false
    @ObservationIgnored private var lastShot = Date.distantPast
    @ObservationIgnored private var shotGeneration = 0
    @ObservationIgnored private var tried: Set<String> = []      // seit der letzten Runde schon angefragt
    private let shotsAllowed = Flag()       // auch für bereits eingereihte Screenshots
    private let shotQueue: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .utility; return q
    }()
    var busy = false
    var progress: Double? = nil      // nil = nichts aktiv
    var progressText = ""
    var loadedOnce = false
    var refreshing = false           // nur manuell ausgelöste Aktualisierung
    private var stateOverrides: [String: String] = [:] { didSet { updateSummary() } }
    private var busyCounts: [String: Int] = [:]
    func isBusy(_ udid: String) -> Bool { busyCounts[udid] != nil }
    var hidden: Set<String> = [] { didSet { updateSummary() } }   // gerade gelöschte Geräte: sofort ausblenden
    @ObservationIgnored private var pending = 0
    var visible: [Device] {
        devices.compactMap { d in
            if hidden.contains(d.udid) { return nil }
            guard let state = stateOverrides[d.udid] else { return d }
            var copy = d; copy.state = state
            return copy
        }
    }
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var needsRescan = false
    // Lokal bekannter Stand nach einer Aktion (state nil = gelöscht), gilt gegenüber älteren Scans.
    @ObservationIgnored private var pins: [String: (epoch: Int, state: String?)] = [:]
    @ObservationIgnored private var epoch = 0      // zählt abgeschlossene Geräte-Aktionen
    @ObservationIgnored private var windowVisible = false
    @ObservationIgnored private var forceFull = false     // nächster Scan muss voll sein (Aktion, Fenster sichtbar)

    nonisolated static let cores = ProcessInfo.processInfo.activeProcessorCount
    // CPU entspricht der Spalte „CPU gesamt“ (Summe der Zeilenwerte).
    private func updateSummary() {
        let v = visible
        let s = Summary(running: v.filter { $0.state == "Booted" }.count,
                        booting: v.filter { $0.state == "Booting" }.count,
                        cpu: Int((v.reduce(0) { $0 + $1.cpu } / Double(Self.cores)).rounded()))
        if s != summary { summary = s }
    }

    func start() {
        guard loop == nil else { return }
        shotsAllowed.value = false
        observeVisibility()
        updateVisibility()
        loop = Task {
            while !Task.isCancelled {
                needsRescan = false
                await scanOnce()
                if needsRescan { continue }
                await pause()
            }
        }
    }

    private func observeVisibility() {
        _ = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateVisibility() }
        }
        // Beim Schließen ist das Fenster noch „sichtbar“: erst danach prüfen.
        _ = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateVisibility() } }
        }
    }

    // Sichtbar heißt: nicht minimiert, verdeckt oder auf einem anderen Space (auch ohne Vordergrund).
    private func updateVisibility() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        guard visible != windowVisible else { return }
        windowVisible = visible
        shotsAllowed.value = visible
        guard visible else { return }
        lastShot = .distantPast
        updateStaleShots()
        fetchShots()
        refresh()
    }

    private func pause() async {
        let seconds = windowVisible ? 3 : 5
        let s = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        sleeper = s
        await s.value
        sleeper = nil
    }

    private func report(_ v: Double?, _ t: String = "") {
        progress = v; if !t.isEmpty { progressText = t }
    }

    func refreshManually() {
        refreshing = true
        refresh()
    }

    func refresh() {
        needsRescan = true
        forceFull = true
        sleeper?.cancel()
    }

    private func scanOnce() async {
        let manual = refreshing
        let start = epoch
        let full = windowVisible || forceFull || !loadedOnce
        forceFull = false
        if !busy && !loadedOnce { report(0, String(localized: "Starting …")) }
        let rep: @Sendable (Double, String) -> Void = { v, t in
            DispatchQueue.main.async {     // FIFO, anders als Task { @MainActor }
                MainActor.assumeIsolated {
                    guard !self.busy, !self.loadedOnce else { return }
                    self.report(v, t)
                }
            }
        }
        let (devs, ls) = await withCheckedContinuation { (c: CheckedContinuation<([Device], String), Never>) in
            Scanner.queue.async(qos: full ? .userInitiated : .utility) {
                let devs = Scanner.scan(extraSets: [], full: full, progress: rep)
                var l = [Double](repeating: 0, count: 3); getloadavg(&l, 3)
                c.resume(returning: (devs, String(format: "%.1f / %.1f / %.1f", l[0], l[1], l[2])))
            }
        }
        // Ein nach dem Abschluss gestarteter Scan löst die Anheftung ab.
        pins = pins.filter { $0.value.epoch > start }
        let merged = devs.compactMap { d in
            guard let pin = pins[d.udid] else { return d }
            guard let state = pin.state else { return nil }
            var copy = d; copy.state = state
            return copy
        }
        // Nur bei Änderungen zuweisen, sonst wird die Liste unnötig neu berechnet.
        if devices != merged { devices = merged }
        updateVisibility()     // Absicherung, falls eine Benachrichtigung ausbleibt
        load = ls; updated = Date()
        if !loadedOnce { loadedOnce = true }
        if manual { refreshing = false }
        if !busy && progress != nil { report(nil) }
        pruneShots()
        updateStaleShots()
        fetchShots()
    }

    private func pruneShots() {
        let booted = Set(devices.filter { $0.state == "Booted" }.map(\.udid))
        tried.formIntersection(booted)
        let gone = shots.keys.filter { !booted.contains($0) }
        for udid in gone { shots[udid] = nil }
    }

    private func updateStaleShots() {
        let stale = Set(shots.filter { Date().timeIntervalSince($0.value.taken) > 45 }.keys)
        if stale != staleShots { staleShots = stale }
    }

    // Vorschauen laufen getrennt vom Scan, damit langsame Screenshots die Liste nicht aufhalten.
    // Alle 15 s werden alle erneuert; Geräte ohne Vorschau kommen sofort dran (einmal je Runde).
    private func fetchShots() {
        guard showPreview, windowVisible, !shooting else { return }
        let booted = devices.filter { $0.state == "Booted" }
        let due = Date().timeIntervalSince(lastShot) >= 15
        let targets = due ? booted : booted.filter { shots[$0.udid] == nil && !tried.contains($0.udid) }
        guard !targets.isEmpty else { return }
        if due { lastShot = Date(); tried = [] }
        tried.formUnion(targets.map(\.udid))
        shooting = true
        let gen = shotGeneration
        let allowed = shotsAllowed
        for d in targets {
            shotQueue.addOperation {
                guard allowed.value, let img = Scanner.screenshot(d) else { return }   // alte Vorschau behalten
                let taken = Date()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard gen == self.shotGeneration,
                              self.devices.contains(where: { $0.udid == d.udid && $0.state == "Booted" }) else { return }
                        self.shots[d.udid] = Shot(image: NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height)), taken: taken)
                        self.staleShots.remove(d.udid)
                    }
                }
            }
        }
        shotQueue.addBarrierBlock {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.shooting = false
                    // Währenddessen umgeschaltet oder reaktiviert: gleich neu holen.
                    if self.lastShot == .distantPast { self.fetchShots() }
                }
            }
        }
    }

    func preview(for d: Device) -> Preview {
        guard showPreview else { return .off }
        if let shot = shots[d.udid] { return staleShots.contains(d.udid) ? .stale : .image(shot.image) }
        return d.state == "Booted" ? .loading : .off
    }

    func act(_ action: String, _ d: Device) {
        let state = ["boot": "Booting", "shutdown": "Shutting Down"][action]
        let label: String
        switch action {
        case "boot": label = String(localized: "Boot \(d.name)")
        case "shutdown": label = String(localized: "Shut down \(d.name)")
        case "delete": label = String(localized: "Delete \(d.name)")
        case "erase": label = String(localized: "Reset \(d.name)")
        case "open": label = String(localized: "Open window of \(d.name)")
        default: label = "\(action) \(d.name)"
        }
        perform(label, on: [d], state: state, hide: action == "delete" ? [d.udid] : []) { _ in
            if action == "open" {
                return Sh.run(["open", "-a", "Simulator", "--args", "-CurrentDeviceUDID", d.udid], timeout: Sh.actionTimeout)
            }
            return Sh.simctl(d.setPath, [action, d.udid], timeout: Sh.actionTimeout)
        }
    }

    func bulk(_ action: String, _ devs: [Device]) {
        let hide: Set<String> = action == "delete" ? Set(devs.map(\.udid)) : []
        let n = devs.count
        let label: String
        switch action {
        case "shutdown": label = String(localized: "Stop devices (\(n))")
        case "boot": label = String(localized: "Start devices (\(n))")
        case "delete": label = String(localized: "Delete devices (\(n))")
        default: label = "\(action) (\(n))"
        }
        let state = ["boot": "Booting", "shutdown": "Shutting Down"][action]
        batch(label, action, on: devs, okCodes: [0, 149, 164], state: state, hide: hide)
    }

    func stopAll() {
        let running = visible.filter { $0.isRunning }
        batch(String(localized: "Stop devices (\(running.count))"), "shutdown", on: running, okCodes: [0, 149], state: "Shutting Down")
    }

    // Gemeinsam für Zählung und Löschen: nur gestoppte Geräte aus XCTestDevices, keine anderen --set-Verzeichnisse.
    nonisolated static func isIdleClone(_ d: Device) -> Bool { d.setPath == Scanner.xctestDevices && !d.isRunning }

    func deleteIdle() {
        let victims = visible.filter(Self.isIdleClone)
        batch(String(localized: "Delete clones (\(victims.count))"), "delete", on: victims, okCodes: [0], hide: Set(victims.map(\.udid)))
    }

    // Sammelaktion mit höchstens 4 gleichzeitigen simctl-Aufrufen.
    private func batch(_ l: String, _ action: String, on devs: [Device], okCodes: Set<Int32>, state: String? = nil, hide: Set<String> = []) {
        perform(l, on: devs, state: state, hide: hide) { report in
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 4
            queue.qualityOfService = .userInitiated
            let tally = Tally()
            report.progress(0, "0/\(devs.count)")
            for d in devs {
                queue.addOperation {
                    let r = Sh.simctl(d.setPath, [action, d.udid], timeout: Sh.actionTimeout)
                    let ok = okCodes.contains(r.code)
                    tally.add(failed: ok ? nil : (d.name, r.err)) { count in
                        report.progress(Double(count) / Double(devs.count), "\(d.name) (\(count)/\(devs.count))")
                    }
                    report.done(d.udid, ok)
                }
            }
            queue.waitUntilAllOperationsAreFinished()
            let failures = tally.failures
            return (failures.isEmpty ? 0 : 1, "", Self.describe(failures))
        }
    }

    private nonisolated static func describe(_ failures: [(name: String, err: String)]) -> String {
        guard let first = failures.first else { return "" }
        var names = failures.prefix(3).map { $0.name.count > 30 ? $0.name.prefix(29) + "…" : $0.name }.joined(separator: ", ")
        if failures.count > 3 { names += " … " + String(localized: "and \(failures.count - 3) more") }
        // simctl beginnt oft mit einer Zeile, die auf ":" endet; die eigentliche Meldung folgt dann.
        let lines = first.err.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var reason = lines.first ?? ""
        if reason.hasSuffix(":"), lines.count > 1 { reason += " " + lines[1] }
        return String(localized: "\(names) failed") + (reason.isEmpty ? "" : " – \(reason)")
    }

    // Noch nicht abgeschlossene Geräte einer Aktion.
    @MainActor private final class Job {
        var open: [String]
        init(_ ids: [String]) { open = ids }
    }

    private func perform(_ l: String, on targets: [Device], state: String? = nil, hide: Set<String> = [], _ work: @escaping @Sendable (Callbacks) -> (code: Int32, out: String, err: String)) {
        let ids = targets.map(\.udid)
        let job = Job(ids)
        pending += 1; busy = true; hidden.formUnion(hide)
        for id in ids {
            busyCounts[id, default: 0] += 1
            if let state { stateOverrides[id] = state }
        }
        message = "\(l) …"; report(0, l)
        // Alle Rückmeldungen über die Main-Queue: FIFO, finish läuft garantiert zuletzt.
        let rep: @Sendable (Double, String) -> Void = { v, t in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.report(v, t) } }
        }
        let done: @Sendable (String, Bool) -> Void = { id, ok in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = job.open.firstIndex(of: id) else { return }
                    job.open.remove(at: i)
                    self.complete(id, ok: ok, state: state, delete: hide.contains(id))
                    self.refresh()
                }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = work(Callbacks(progress: rep, done: done))
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.finish(l, job: job, state: state, hide: hide, result: r) }
            }
        }
    }

    private func complete(_ id: String, ok: Bool, state: String?, delete: Bool) {
        epoch += 1
        if ok {
            if delete {
                pins[id] = (epoch, nil)
                devices.removeAll { $0.udid == id }
            } else if let state {
                // Bis zum Folgescan nicht auf den alten Status zurückspringen.
                let done = state == "Shutting Down" ? "Shutdown" : state
                pins[id] = (epoch, done)
                if let i = devices.firstIndex(where: { $0.udid == id }) { devices[i].state = done }
            }
        }
        if delete { hidden.remove(id) }   // bei Fehler erscheint die Zeile wieder
        let n = (busyCounts[id] ?? 1) - 1
        busyCounts[id] = n > 0 ? n : nil
        if n <= 0 { stateOverrides[id] = nil }
    }

    private func finish(_ l: String, job: Job, state: String?, hide: Set<String>, result r: (code: Int32, out: String, err: String)) {
        pending -= 1; busy = pending > 0
        let ok = r.code == 0 || r.code == 149 || r.code == 164
        message = ok ? "✓ \(l)" : "✗ \(l): \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))"
        for id in job.open { complete(id, ok: ok, state: state, delete: hide.contains(id)) }
        job.open = []
        report(busy ? 0.5 : 1, String(localized: "Done"))
        refresh()
    }
}
