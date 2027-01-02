import AppKit
import ApplicationServices

/// macOS 27.3 split Accessibility into "all apps" and "chosen apps". Cloche reads every app's icon, so it needs the first.
enum Trust {
    private static func symbol(_ n: String) -> String? {
        guard let s = dlsym(UnsafeMutableRawPointer(bitPattern: -2), n) else { return nil }
        return s.load(as: CFString?.self) as String?
    }
    private static func options(prompt: Bool) -> CFDictionary {
        var o: [String: Any] = ["AXTrustedCheckOptionPrompt": prompt]
        if let k = symbol("kAXTrustedCheckOptionTargetBundleIdentifier"), let v = symbol("kAXTrustedCheckTargetAllApplications") { o[k] = v }
        return o as CFDictionary
    }
    static var granted: Bool { AXIsProcessTrustedWithOptions(options(prompt: false)) }
    static func request() {
        _ = AXIsProcessTrustedWithOptions(options(prompt: true))
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

struct Extra: Hashable, Sendable {
    let bundleID: String
    let pid: pid_t
    let index: Int
    let title: String?
}

/// One line of another app's menu, copied so it can open under a bead.
struct MenuLine: @unchecked Sendable {
    let title: String, enabled: Bool, checked: Bool, separator: Bool
    let children: [MenuLine]
    let element: AXUIElement
}

/// Reads and presses other apps' menu bar icons. Every call here talks to another process: keep it off the main thread.
enum Extras {
    static let queue = DispatchQueue(label: "cloche.extras", qos: .userInitiated)

    static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    static func kids(_ e: AXUIElement) -> [AXUIElement] { attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func text(_ e: AXUIElement, _ n: String) -> String? {
        guard let s = attr(e, n) as? String, !s.isEmpty else { return nil }
        return s
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var o = CGPoint.zero, z = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }

    static func elements(_ pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let bar = attr(app, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        let found = kids(bar as! AXUIElement)
        found.forEach { AXUIElementSetMessagingTimeout($0, 0.25) }
        return found
    }

    static func scan(_ apps: [(pid_t, String)]) -> [Extra] {
        let lock = NSLock()
        var out: [Extra] = []
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let (pid, id) = apps[i]
            let found = elements(pid).enumerated().map { Extra(bundleID: id, pid: pid, index: $0, title: text($1, kAXTitleAttribute)) }
            lock.withLock { out += found }
        }
        return out
    }

    /// Processes macOS is giving a place in the bar right now.
    static func drawn() -> Set<pid_t> {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier else { return [] }
        let root = AXUIElementCreateApplication(agent)
        AXUIElementSetMessagingTimeout(root, 0.25)
        var out = Set<pid_t>()
        func walk(_ e: AXUIElement, _ depth: Int) {
            AXUIElementSetMessagingTimeout(e, 0.25)
            for k in kids(e) {
                var p: pid_t = 0
                guard AXUIElementGetPid(k, &p) == .success else { continue }
                if p != agent { out.insert(p) } else if depth < 2 { walk(k, depth + 1) }
            }
        }
        for w in attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(w, 0) }
        return out
    }

    static func menu(of x: Extra) -> [MenuLine]? {
        let all = elements(x.pid)
        guard all.indices.contains(x.index) else { return nil }
        let deadline = Date().addingTimeInterval(0.9)
        var count = 0
        func sub(_ e: AXUIElement) -> AXUIElement? { kids(e).first { text($0, kAXRoleAttribute) == kAXMenuRole } }
        func lines(_ m: AXUIElement, _ depth: Int) -> [MenuLine]? {
            var out: [MenuLine] = []
            for e in kids(m) {
                guard Date() < deadline else { return nil }
                count += 1; if count > 250 { break }
                let title = text(e, kAXTitleAttribute) ?? ""
                let on = attr(e, kAXEnabledAttribute) as? Bool ?? false
                let s = sub(e)
                if title.isEmpty, on || s != nil { continue }
                var children: [MenuLine] = []
                if let s, depth < 3 { guard let c = lines(s, depth + 1) else { return nil }; children = c }
                out.append(MenuLine(title: title, enabled: on, checked: text(e, kAXMenuItemMarkCharAttribute) != nil,
                                    separator: title.isEmpty, children: children, element: e))
            }
            return out
        }
        guard let root = sub(all[x.index]), let top = lines(root, 0), top.contains(where: { !$0.separator }) else { return nil }
        return top
    }

    static func press(_ e: AXUIElement, wait: Float = 1) -> AXError {
        AXUIElementSetMessagingTimeout(e, wait)
        return AXUIElementPerformAction(e, kAXPressAction as CFString)
    }

    /// Turns to one of Activity Monitor's tabs (CPU, Memory, Energy, Disk, Network) once its window is up.
    static func chooseTab(_ n: Int, of pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        func group(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
            if text(e, kAXRoleAttribute) == kAXRadioGroupRole, kids(e).count == 5 { return e }
            guard depth > 0 else { return nil }
            for k in kids(e) { if let g = group(k, depth - 1) { return g } }
            return nil
        }
        for _ in 0..<40 {
            for w in attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                guard let bar = kids(w).first(where: { text($0, kAXRoleAttribute) == kAXToolbarRole }), let g = group(bar, 4) else { continue }
                AXUIElementPerformAction(kids(g)[n], kAXPressAction as CFString); return
            }
            usleep(100_000)
        }
    }

    static func windows(_ pid: pid_t) -> Set<CGWindowID> {
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
    }

    /// Presses the icon where it is. True once the app visibly answered.
    static func pressAndWatch(_ x: Extra) -> Set<CGWindowID>? {
        let all = elements(x.pid)
        guard all.indices.contains(x.index) else { return nil }
        let before = windows(x.pid)
        let wasFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == x.pid
        // An app tracking a real menu doesn't answer until the menu closes, so a timeout means it opened.
        if press(all[x.index]) == .cannotComplete { return windows(x.pid).subtracting(before) }
        for _ in 0..<16 {
            let new = windows(x.pid).subtracting(before)
            if !new.isEmpty { return new }
            if !wasFront, NSWorkspace.shared.frontmostApplication?.processIdentifier == x.pid { return [] }
            usleep(50_000)
        }
        return nil
    }

    /// Slides a popover that opened at its hidden icon over to Cloche's icon. Real menus can't be moved: macOS places
    /// those itself. Ordinary windows, and anything not hanging from the bar, stay where their app put them.
    static func tuck(_ ids: Set<CGWindowID>, of pid: pid_t, under x: CGFloat, within screens: [CGRect]) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        // A popover can be several windows, and moving one may carry the others along. So move one, then look again.
        for _ in 0..<4 {
            let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let off: [(CGRect, CGPoint)] = all.compactMap { w in
                guard (w[kCGWindowNumber as String] as? CGWindowID).map(ids.contains) == true,
                      let layer = w[kCGWindowLayer as String] as? Int, layer > 0, layer != Int(CGWindowLevelForKey(.popUpMenuWindow)),
                      let d = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: d),
                      let s = screens.first(where: { $0.minX <= f.midX && f.midX < $0.maxX && abs(f.minY - $0.minY) < 60 }),
                      s.minX <= x, x < s.maxX, f.width < s.width - 16 else { return nil }
                let to = min(max(x - f.width / 2, s.minX + 8), s.maxX - f.width - 8)
                return abs(to - f.minX) > 2 ? (f, CGPoint(x: to, y: f.minY)) : nil
            }
            // The smallest is the popover itself; a bigger one is the frame or shadow around it.
            guard let (f, target) = off.min(by: { $0.0.width * $0.0.height < $1.0.width * $1.0.height }) else { return }
            var to = target
            guard let e = (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first(where: { frame($0).map { abs($0.minX - f.minX) < 2 && abs($0.width - f.width) < 2 } == true }),
                  let v = AXValueCreate(.cgPoint, &to), AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, v) == .success else { return }
            usleep(40_000)
        }
    }

    /// Waits until a lent icon has settled in the bar.
    static func waitUntilDrawn(_ x: Extra, bars: [CGRect]) -> Bool {
        var last: CGRect?, same = 0
        for _ in 0..<60 {
            let all = elements(x.pid)
            if all.indices.contains(x.index), let f = frame(all[x.index]), f.width > 4, bars.contains(where: { $0.intersects(f) }) {
                same = f == last ? same + 1 : 0; last = f
                if same >= 6 { return true }
            }
            usleep(50_000)
        }
        return false
    }

    static func waitUntilClosed(_ ids: Set<CGWindowID>, pid: pid_t) {
        guard !ids.isEmpty else { usleep(1_500_000); return }
        for _ in 0..<600 where !windows(pid).isDisjoint(with: ids) { usleep(200_000) }
    }
}
