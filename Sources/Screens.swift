import AppKit
import IOKit
import Observation

/// The displays whose light can be changed, and the way to turn them all off while the Mac keeps running.
/// Every display does it in its own hardware. A MacBook's own goes through Apple's DisplayServices; any other one is asked
/// over its cable (DDC/CI), the method of the MIT-licensed MonitorControl. Both are private, so each is looked up as Cloche runs,
/// and a display that can't be reached simply isn't listed.
@Observable @MainActor
final class Screens {
    struct Screen: Identifiable, Equatable { let id: CGDirectDisplayID; var name: String, builtIn = false, level: Double? }

    private(set) var all: [Screen] = []
    var list: [Screen] { Array(all.filter { $0.level != nil }.prefix(3)) }
    @ObservationIgnored private var wires: [CGDirectDisplayID: Wire] = [:]
    @ObservationIgnored private var wanted: [CGDirectDisplayID: Double] = [:]
    @ObservationIgnored private var writing = false
    @ObservationIgnored private let queue = DispatchQueue(label: "cloche.screens", qos: .userInitiated)
    #if DEMO
    /// Test build only: made-up displays. Nothing is read or changed.
    func pretend(_ s: [Screen]) { all = s }
    #endif

    init() {
        #if !DEMO
        find()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.find() } }
        #endif
    }

    // MARK: Light

    /// How to reach a display, and what an earlier reading taught about it.
    private enum Wire { case own, cable(Cable, Traits) }
    private struct Traits { var known = false, light = 100, contrast = 0, usual = 0 }       // usual: the contrast its owner chose
    /// Many monitors still glow at brightness 0. The bottom of the scale then lowers the contrast too.
    nonisolated private static let deep = 0.3

    private func find() {
        let cables = Cable.byPlace()
        var found: [Screen] = [], next: [CGDirectDisplayID: Wire] = [:]
        for s in NSScreen.screens {
            guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let own = CGDisplayIsBuiltin(id) != 0
            if own { guard Private.getLight != nil, Private.setLight != nil else { continue }; next[id] = .own }
            else if let info = Private.about?(id)?.takeRetainedValue() as NSDictionary?, let place = info["IODisplayLocation"] as? String, let c = cables[place] {
                if case .cable(_, let t) = wires[id] { next[id] = .cable(c, t) } else { next[id] = .cable(c, Traits()) }
            } else { continue }
            found.append(Screen(id: id, name: own ? L("Built-in Display") : s.localizedName, builtIn: own, level: all.first { $0.id == id }?.level))
        }
        all = found; wires = next; wanted = wanted.filter { next[$0.key] != nil }
        read()
    }

    /// Reads and writes share one queue: a monitor can only follow one conversation at a time.
    func read() {
        #if !DEMO
        for (id, w) in wires {
            queue.async {
                switch w {
                case .own:
                    var v: Float = 0; let ok = Private.getLight?(id, &v) == 0
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.learn(id, ok ? Double(v) : nil) } }
                case .cable(let c, let before):
                    let light = c.ask(Cable.light), contrast = light == nil ? nil : c.ask(Cable.contrast)
                    DispatchQueue.main.async { MainActor.assumeIsolated {
                        guard let light else { return self.learn(id, nil) }
                        var t = Traits(known: true, light: light.most, contrast: before.contrast, usual: before.usual), v = Double(light.now) / Double(light.most)
                        let saved = Self.note(id)
                        if let contrast {
                            t.contrast = contrast.most
                            // Lowered by Cloche earlier: the owner's own contrast is the one written down.
                            if let saved, saved.lowered { t.usual = saved.usual } else { t.usual = contrast.now; Self.write(Note(usual: contrast.now, lowered: false), id) }
                        }
                        if t.contrast > 0, t.usual > 0 {
                            if light.now == 0, let contrast, saved?.lowered == true { v = Self.deep * Double(contrast.now) / Double(t.usual) } else { v = Self.deep + (1 - Self.deep) * v }
                        }
                        self.wires[id] = .cable(c, t); self.learn(id, v)
                    } }
                }
            }
        }
        #endif
    }
    private func learn(_ id: CGDirectDisplayID, _ v: Double?) {
        guard wanted[id] == nil, let i = all.firstIndex(where: { $0.id == id }), all[i].level != v else { return }
        all[i].level = v
    }

    func set(_ id: CGDirectDisplayID, _ v: Double) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].level = min(1, max(0, v)); wanted[id] = all[i].level
        flush()
    }
    /// Only the newest wish is sent once the one before it has landed, so a drag never queues up.
    private func flush() {
        guard !writing, let (id, v) = wanted.first else { return }
        wanted[id] = nil
        guard let w = wires[id] else { return flush() }
        if case .cable(_, let t) = w, !t.known { return flush() }
        writing = true
        queue.async { Self.apply(w, id, v); DispatchQueue.main.async { MainActor.assumeIsolated { self.writing = false; self.flush() } } }
    }
    nonisolated private static func apply(_ w: Wire, _ id: CGDirectDisplayID, _ v: Double) {
        guard case .cable(let c, let t) = w else { _ = Private.setLight?(id, Float(v)); return }
        guard t.contrast > 0, t.usual > 0 else { _ = c.tell(Cable.light, Int((v * Double(t.light)).rounded())); return }
        let light = v >= deep ? Int(((v - deep) / (1 - deep) * Double(t.light)).rounded()) : 0, contrast = v >= deep ? t.usual : Int((v / deep * Double(t.usual)).rounded())
        func shade() { if c.tell(Cable.contrast, contrast) { write(Note(usual: t.usual, lowered: contrast < t.usual), id) } }
        // The darker step first on the way down and last on the way up, so nothing flashes.
        if light == 0 { _ = c.tell(Cable.light, 0); shade() } else { shade(); _ = c.tell(Cable.light, light) }
    }

    /// Gives every monitor its own contrast back. Waits two seconds at most, so quitting never hangs on a monitor that went quiet.
    func restore() {
        let wires = wires, done = DispatchSemaphore(value: 0)
        queue.async {
            for (id, w) in wires { if case .cable(let c, _) = w, let n = Self.note(id), n.lowered, c.tell(Cable.contrast, n.usual) { Self.write(Note(usual: n.usual, lowered: false), id) } }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
    /// Written down for each monitor, so its contrast comes back even after a crash.
    private struct Note: Codable { var usual: Int, lowered: Bool }
    nonisolated private static func key(_ id: CGDirectDisplayID) -> String? { CGDisplayCreateUUIDFromDisplayID(id).map { "display " + (CFUUIDCreateString(nil, $0.takeRetainedValue()) as String) } }
    nonisolated private static func note(_ id: CGDirectDisplayID) -> Note? { key(id).flatMap(UserDefaults.standard.data).flatMap { try? JSONDecoder().decode(Note.self, from: $0) } }
    nonisolated private static func write(_ n: Note, _ id: CGDirectDisplayID) { if let k = key(id) { UserDefaults.standard.set(try? JSONEncoder().encode(n), forKey: k) } }

    // MARK: Off

    /// Any touch wakes a display, also the hand still on the mouse after the click. So this waits for a quiet moment first.
    func turnOff(giveUp: Date = Date().addingTimeInterval(5)) {
        #if !DEMO
        if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) < 0.3, Date() < giveUp {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.turnOff(giveUp: giveUp) }; return
        }
        sleepNow(tries: 3)
        #endif
    }
    private func sleepNow(tries: Int) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]; try? p.run()
        watch(since: Date(), pointer: NSEvent.mouseLocation, slept: nil, tries: tries)
    }
    /// A finger resting on a Magic Mouse wakes the display without moving the pointer. If nobody moved, clicked or typed, it goes back to sleep.
    private func watch(since: Date, pointer: CGPoint, slept: Date?, tries: Int) {
        let dark = CGDisplayIsAsleep(CGMainDisplayID()) != 0, slept = slept ?? (dark ? Date() : nil)
        if !dark, let slept {
            let p = NSEvent.mouseLocation, kinds: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
            let meant = hypot(p.x - pointer.x, p.y - pointer.y) > 3 || kinds.contains { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < Date().timeIntervalSince(slept) }
            if !meant, tries > 0 { sleepNow(tries: tries - 1) }
            return
        }
        guard Date().timeIntervalSince(since) < 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.watch(since: since, pointer: pointer, slept: slept, tries: tries) }
    }
}

private enum Private {
    typealias Make = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    typealias Talk = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    typealias About = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static func find<T>(_ library: String?, _ name: String, _ t: T.Type) -> T? { dlopen(library, RTLD_NOW).flatMap { dlsym($0, name) }.map { unsafeBitCast($0, to: t) } }
    private static let services = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    static let make = find(nil, "IOAVServiceCreateWithService", Make.self)
    static let send = find(nil, "IOAVServiceWriteI2C", Talk.self), hear = find(nil, "IOAVServiceReadI2C", Talk.self)
    static let about = find("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", "CoreDisplay_DisplayCreateInfoDictionary", About.self)
    static let getLight = find(services, "DisplayServicesGetBrightness", Get.self), setLight = find(services, "DisplayServicesSetBrightness", Set.self)
}

/// One monitor at the other end of a cable.
private struct Cable {
    static let light: UInt8 = 0x10, contrast: UInt8 = 0x12
    private static let chip: UInt32 = 0x37, place: UInt32 = 0x51
    let service: CFTypeRef

    /// Monitors disagree about the request's checksum: most follow the standard, some only answer the shorter one.
    func ask(_ code: UInt8) -> (now: Int, most: Int)? {
        guard let send = Private.send, let hear = Private.hear else { return nil }
        for seed: UInt8 in [0x6E ^ 0x51, 0x6E] {
            var q = Self.frame([code], seed)
            for _ in 0..<3 {
                for _ in 0..<2 { usleep(10_000); _ = send(service, Self.chip, Self.place, &q, UInt32(q.count)) }
                usleep(50_000)
                var r = [UInt8](repeating: 0, count: 11)
                if hear(service, Self.chip, 0, &r, 11) == 0, r[0..<10].reduce(0x50, ^) == r[10], r[2] == 2, r[3] == 0, r[4] == code {
                    let most = Int(r[6]) << 8 | Int(r[7]), now = Int(r[8]) << 8 | Int(r[9])
                    if most > 0 { return (min(now, most), most) }
                }
                usleep(20_000)
            }
        }
        return nil
    }
    func tell(_ code: UInt8, _ v: Int) -> Bool {
        guard let send = Private.send else { return false }
        var q = Self.frame([code, UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)], 0x6E ^ 0x51)
        for _ in 0..<5 { usleep(10_000); if send(service, Self.chip, Self.place, &q, UInt32(q.count)) == 0 { return true }; usleep(20_000) }
        return false
    }
    private static func frame(_ b: [UInt8], _ seed: UInt8) -> [UInt8] { let f = [UInt8(0x80 | (b.count + 1)), UInt8(b.count)] + b; return f + [f.reduce(seed, ^)] }

    /// Each cable by the place of its picture in the system's registry, the same place macOS gives for the display.
    static func byPlace() -> [String: Cable] {
        guard let make = Private.make else { return [:] }
        var all: [String: Cable] = [:], picture: String?, it = io_iterator_t()
        let root = IORegistryGetRootEntry(kIOMainPortDefault); defer { IOObjectRelease(root) }
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        while case let e = IOIteratorNext(it), e != IO_OBJECT_NULL {
            defer { IOObjectRelease(e) }
            var n = [CChar](repeating: 0, count: 128); IORegistryEntryGetName(e, &n)
            switch String(cString: n) {
            case "AppleCLCD2", "IOMobileFramebufferShim": var p = [CChar](repeating: 0, count: 512); IORegistryEntryGetPath(e, kIOServicePlane, &p); picture = String(cString: p)
            case "DCPAVServiceProxy":
                guard let p = picture else { continue }
                if IORegistryEntryCreateCFProperty(e, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String == "External", let s = make(kCFAllocatorDefault, e)?.takeRetainedValue() { all[p] = Cable(service: s) }
                picture = nil
            default: break
            }
        }
        return all
    }
}
