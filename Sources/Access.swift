import AppKit
import Observation
import notify

/// Apps that can watch or control other apps ("System & App Protection Override"), as macOS itself records them.
/// Reading that record needs no permission. Quieting macOS's capsule does, and is only ever done from the card's switch.
@Observable @MainActor
final class Access {
    struct Client: Sendable, Equatable, Identifiable {
        let id: String              // bundle ID, or a path for a bare program
        var name: String, path: String?
        var listens = false         // follows the keyboard and mouse
        var reached: [String] = []  // other apps, latest first
        var last = 0.0              // seconds since it was last used
    }

    private(set) var clients: [Client] = []
    /// The capsule is hidden for the apps in `known`, and for no others: a new app brings macOS's own capsule back.
    private(set) var quiet = UserDefaults.standard.bool(forKey: "quiet")
    private(set) var known = Set(UserDefaults.standard.stringArray(forKey: "known") ?? [])
    private(set) var working = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private static let queue = DispatchQueue(label: "cloche.access", qos: .userInitiated)

    func isNew(_ c: Client) -> Bool { quiet && !known.contains(c.id) }
    var fresh: [Client] { clients.filter(isNew) }

    func watch(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        read()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.read() } }
        t.tolerance = 0.4; RunLoop.main.add(t, forMode: .common); timer = t
    }
    func read(_ then: (@MainActor () -> Void)? = nil) {
        Self.queue.async { [weak self] in
            let list = Pill.clients()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if let self, let list, list != self.clients { self.clients = list }
                then?()
            } }
        }
    }

    // MARK: The switch

    #if DEMO
    func pretend(_ list: [Client], known k: Set<String>, quiet q: Bool) { timer?.invalidate(); timer = nil; clients = list; known = k; quiet = q }
    #endif

    /// Don't change the system while we can't verify what we see; showing the alert again never needs a check.
    private nonisolated func canWrite() -> Bool { Trust.granted }

    /// Calls back with false when macOS refused, which means Cloche hasn't been allowed to change that file yet.
    func setQuiet(_ on: Bool, _ done: @escaping @MainActor (Bool) -> Void) {
        guard !working else { return }
        working = true
        let ids = clients.map(\.id)
        Self.queue.async { [weak self] in
            let ok = on ? ((self?.canWrite() ?? false) && Pill.hush(ids)) : Pill.restore()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.working = false
                if ok { self.quiet = on; if on { self.known = Set(ids) }; self.save() } else if on { Self.queue.async { _ = Pill.restore() } }
                done(ok)
            } }
        }
    }
    /// One app joins or leaves the ones the capsule stays quiet about.
    func trust(_ c: Client, _ on: Bool) {
        guard quiet else { return }
        Self.queue.async { [weak self] in
            let ok = on ? ((self?.canWrite() ?? false) && Pill.hush([c.id])) : Pill.restore([c.id])
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, ok else { return }
                if on { self.known.insert(c.id) } else { self.known.remove(c.id) }
                self.save()
            } }
        }
    }
    private func save() {
        UserDefaults.standard.set(quiet, forKey: "quiet"); UserDefaults.standard.set(known.sorted(), forKey: "known")
    }
    /// Cloche undoes everything when it quits, so it starts by putting the choice back.
    /// If macOS no longer allows it, the switch goes off rather than claim something that isn't so.
    func resume() {
        guard quiet else { return }
        let ids = known.sorted()
        Self.queue.async { [weak self] in
            // Don't re-hide the capsule when Accessibility was revoked; the quit-time restore already put it back.
            guard let self, self.canWrite() else { return }
            guard !Pill.hush(ids), Pill.saved() != nil else { return }
            _ = Pill.restore()
            DispatchQueue.main.async { MainActor.assumeIsolated { self.quiet = false; self.save() } }
        }
    }
    @discardableResult func standDown() -> Bool { Self.queue.sync { Pill.restore() } }
}

/// macOS's list of apps whose capsule is hidden: the same list System Settings changes, app by app.
enum Pill {
    static let agent = "com.apple.accessibility.AXVisualSupportAgent"      // draws the capsule, and a small icon in its place
    static let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Preferences/com.apple.universalaccess.plist")
    private static let source = "com.apple.universalaccess"
    #if DEMO
    static let domain = "com.khizar.cloche.demo.alerts.\(getpid())"                    // tests never touch the real list
    #else
    static let domain = source
    #endif
    static let key = "APIUsageLiveActivityHiddenClients"

    static func clients() -> [Access.Client]? {
        CFPreferencesAppSynchronize(source as CFString)
        guard let data = CFPreferencesCopyAppValue("DisplayInUseState" as CFString, source as CFString) as? Data,
              let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return nil }
        return parse(root, now: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9)
    }
    static func parse(_ root: [String: Any], now: Double) -> [Access.Client] {
        var out: [String: Access.Client] = [:], seen: [String: [String: (name: String, at: Double)]] = [:], last: [String: Double] = [:]
        func meet(_ d: [String: Any]) -> String? {
            guard let raw = d["identityKey"] as? String else { return nil }
            let id = raw.replacingOccurrences(of: "^(bundle|path):", with: "", options: .regularExpression)
            if out[id] == nil {
                let name = (d["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                out[id] = .init(id: id, name: name ?? (id as NSString).lastPathComponent, path: d["bundlePath"] as? String ?? (id.hasPrefix("/") ? id : nil))
            }
            return id
        }
        for c in root["clients"] as? [[String: Any]] ?? [] {
            guard let d = c["client"] as? [String: Any], let id = meet(d) else { continue }
            let taps = c["taps"] as? [[String: Any]] ?? []
            if !taps.isEmpty { out[id]?.listens = true }
            last[id] = ([c["addedTime"], c["lastTimedActivityTime"]] + taps.map { $0["lastAssertedTime"] }).compactMap { $0 as? Double }.max() ?? 0
        }
        for u in root["usage"] as? [[String: Any]] ?? [] {
            guard let s = u["source"] as? [String: Any], let t = u["target"] as? [String: Any], let id = meet(s), let to = t["identityKey"] as? String else { continue }
            let at = (u["usage"] as? [String: Any])?["lastUsageTime"] as? Double ?? 0
            last[id] = max(last[id] ?? 0, at)
            if to.hasPrefix("*") { continue }
            let name = (t["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (to as NSString).lastPathComponent
            if at >= seen[id]?[to]?.at ?? 0 { seen[id, default: [:]][to] = (name, at) }
        }
        return out.values.map { c in
            var c = c
            c.reached = (seen[c.id] ?? [:]).values.sorted { $0.at != $1.at ? $0.at > $1.at : $0.name < $1.name }.map(\.name)
            c.last = (max(0, now - (last[c.id] ?? now)) / 10).rounded() * 10
            return c
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Changing the list

    /// The entries Cloche added. Written down first, so they can always be taken out again; ones that were there before are left alone.
    private static var ledger: [String] {
        get { UserDefaults.standard.stringArray(forKey: "hushed") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "hushed"); UserDefaults.standard.synchronize() }
    }
    static func hush(_ ids: [String]) -> Bool {
        guard let now = saved() else { return false }
        let add = ids.filter { !now.contains($0) }
        ledger += add.filter { !ledger.contains($0) }
        return add.isEmpty || write(add, true)
    }
    static func restore(_ only: [String]? = nil) -> Bool {
        let mine = ledger.filter { only?.contains($0) ?? true }
        guard !mine.isEmpty else { return true }          // nothing owed: an unreadable list is not a failure
        guard let now = saved() else { return false }
        let out = mine.filter(now.contains)
        guard out.isEmpty || write(out, false) else { return false }
        ledger.removeAll(where: mine.contains)
        return true
    }

    /// What is really stored. A separate process reads it, because this one would see its own refused changes as done.
    static func saved() -> [String]? {
        guard let d = run(["export", domain, "-"]), let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] else { return nil }
        guard let v = p[key] else { return [] }
        return v as? [String]
    }
    private static func write(_ ids: [String], _ hidden: Bool) -> Bool {
        #if !DEMO
        typealias Set = @convention(c) (CFString, Bool) -> Bool
        if let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY), let f = dlsym(lib, "_AXAPIUsageSetLiveActivityHiddenForClient") {
            let set = unsafeBitCast(f, to: Set.self)
            ids.forEach { _ = set($0 as CFString, hidden) }
        }
        #endif
        guard let now = saved() else { return false }
        if ids.allSatisfy({ now.contains($0) == hidden }) { return true }
        let list = hidden ? now + ids.filter { !now.contains($0) } : now.filter { !ids.contains($0) }
        guard run(["write", domain, key, "-array"] + list) != nil else { return false }
        #if !DEMO
        notify_post("com.apple.accessibility.api-usage.live-activity-hidden-clients.changed")
        #endif
        guard let after = saved() else { return false }
        return ids.allSatisfy { after.contains($0) == hidden }
    }
    private static func run(_ args: [String]) -> Data? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults"); p.arguments = args
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return p.terminationStatus == 0 ? d : nil
    }

    // MARK: Permission

    /// Choosing the file in this window is what makes macOS allow the change; nothing else is opened up.
    @MainActor static func ask(_ count: Int, _ done: @escaping @MainActor (Bool) -> Void) {
        let p = NSOpenPanel(), only = OnlyFile()
        p.delegate = only; p.directoryURL = file
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false; p.showsHiddenFiles = true
        p.prompt = "Allow"
        p.message = "To hide macOS’s access alert for these \(count) apps, select “com.apple.universalaccess.plist” and click Allow. A new app will still bring the alert back."
        NSApp.activate()
        p.begin { r in
            withExtendedLifetime(only) {}
            guard r == .OK, let url = p.url, url.standardizedFileURL.path == file.standardizedFileURL.path else { return done(false) }
            if let d = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) { UserDefaults.standard.set(d, forKey: "capsuleBookmark") }
            _ = url.startAccessingSecurityScopedResource()
            done(true)
        }
    }
    static func reopen() {
        guard let d = UserDefaults.standard.data(forKey: "capsuleBookmark") else { return }
        var stale = false
        _ = (try? URL(resolvingBookmarkData: d, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale))?.startAccessingSecurityScopedResource()
    }
    private final class OnlyFile: NSObject, NSOpenSavePanelDelegate {
        func panel(_ s: Any, shouldEnable url: URL) -> Bool { url.hasDirectoryPath || url.standardizedFileURL.path == Pill.file.standardizedFileURL.path }
    }
}
