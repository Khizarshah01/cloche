import SwiftUI
import Carbon.HIToolbox

struct AppRow: Identifiable { let id: String; let name: String; let icon: NSImage; var open = true }

@Observable @MainActor
final class Cloche: NSObject, NSApplicationDelegate {
    @ObservationIgnored private var icon: BarIcon!
    @ObservationIgnored private(set) var panel: DeckPanel!
    @ObservationIgnored let switches = SwitchList()
    @ObservationIgnored let plink = Plink()
    @ObservationIgnored let vitals = Vitals()
    @ObservationIgnored let access = Access()
    @ObservationIgnored private var pillWatch: Timer?
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var extras: [String: Extra] = [:]
    @ObservationIgnored private var found: [Bead] = []
    @ObservationIgnored private var lending = false
    @ObservationIgnored private var settled = Set<pid_t>()      // apps whose icons, or lack of one, are known
    @ObservationIgnored private var signals: [DispatchSourceSignal] = []
    @ObservationIgnored private var chosen: MenuLine?
    @ObservationIgnored private var watcher: NSKeyValueObservation?

    var trusted = false
    var folder = false
    var ready: Bool { trusted && folder }
    var unfolded = false
    var apps: [AppRow] = []
    var kept = Set(UserDefaults.standard.stringArray(forKey: "kept") ?? [])

    @ObservationIgnored private var owners: [String: String] = [:]     // which app's switch covers an icon
    private var checking: DispatchWorkItem?
    private var nudges: [String: Int] = [:]
    /// Apps whose icon ignores a press even when it is in the bar: it waits for a real mouse.
    private var deaf = Set<String>()

    // MARK: Life

    func applicationDidFinishLaunching(_ n: Notification) {
        #if !DEMO
        let twins = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if twins.contains(where: { $0.processIdentifier != getpid() }) { exit(0) }
        #endif

        icon = BarIcon()
        icon.item.button?.target = self
        icon.item.button?.action = #selector(iconPressed)
        // The right button acts on release: a menu opened while it is down makes the icon miss the next right-click.
        icon.item.button?.sendAction(on: [.leftMouseDown, .rightMouseUp])

        panel = DeckPanel(vitals: vitals, access: access)
        panel.onPick = { [weak self] in self?.pick($0, secondary: $1) }
        panel.onRelease = { [weak self] b in
            guard let self, let x = extras[b.id] else { return }
            keep(x.bundleID, true)
        }
        panel.onReorder = { [weak self] in self?.saveOrder() }
        panel.onGo = { [weak self] in self?.go(to: $0) }
        panel.onApp = { [weak self] in self?.offer($0, $1, at: $2) }
        panel.onSpeed = { [weak self] in self?.vitals.testSpeed() }
        panel.onClient = { [weak self] in self?.offer($0, at: $1) }
        panel.onQuiet = { [weak self] in self?.flipQuiet() }
        panel.onSettings = { [weak self] in self?.panel.dismiss(); self?.showWindow() }
        panel.onClosed = { [weak self] in
            guard let self else { return }
            icon.set(level: level, gulp: 2.6); plink.rest(); vitals.watch(window?.isVisible == true); access.watch(window?.isVisible == true)
        }
        panel.deck.tray.onFocus = { [weak self] in self?.plink.play($0) }

        // Launch notifications skip apps that live only in the menu bar; the running list includes them.
        watcher = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            // A new app needs a moment before macOS lists its icon.
            for wait in [0.8, 3.2] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self?.sync() } }
        }
        for s in [SIGTERM, SIGINT] {
            signal(s, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: s, queue: .main)
            src.setEventHandler { NSApp.terminate(nil) }; src.resume(); signals.append(src)
        }
        // macOS makes every icon anew after sleep and unlock.
        let again: (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.nudges = [:]; self?.check(after: 3) } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: again)
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: again)
        registerHotKey()
        Pill.reopen(); access.resume(); access.read(); watchPill()
        #if !DEMO
        home = Home { [weak self] in guard let self else { return }; _ = putBack(); NSApp.terminate(nil) }
        #endif
        checkAccess()
        icon.set(level: ready ? 0.6 : 0.15)
        if !ready { showWindow() }
    }

    @ObservationIgnored var home: Home?

    @ObservationIgnored var removed = false
    func applicationWillTerminate(_ n: Notification) { if !removed { _ = restoreSettings() } }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return false }

    func checkAccess() {
        #if DEMO
        if posing { return }
        #endif
        let was = ready
        let t = Trust.granted, f = folder || switches.hasFolder
        if t != trusted { trusted = t }
        if f != folder { folder = f }
        if ready != was {
            recentre()
            if ready { sync() } else { switches.restoreAll(); icon?.set(level: 0.15) }
        }
    }
    func askForFolder() { switches.requestFolder { [weak self] ok in self?.folder = ok; self?.trusted = false; self?.checkAccess() } }

    // MARK: Finding and hiding

    private var level: CGFloat { ready && !unfolded ? min(0.86, 0.22 + CGFloat(found.count) * 0.07) : 0.15 }

    private func candidates() -> [(pid_t, String, NSRunningApplication)] {
        NSWorkspace.shared.runningApplications.compactMap { a in
            guard let id = a.bundleIdentifier, id != Bundle.main.bundleIdentifier, !id.hasPrefix("com.apple."), !a.isTerminated else { return nil }
            return (a.processIdentifier, id, a)
        }
    }

    /// Reads what is there, tucks away what should be, and refreshes the beads.
    func sync() {
        #if DEMO
        if posing { return }
        #endif
        guard ready, !lending else { return }
        let running = candidates()
        let list = running.map { ($0.0, $0.1) }
        Extras.queue.async { [weak self] in
            let scan = Extras.scan(list)
            DispatchQueue.main.async { self?.took(scan, running) }
        }
    }

    private func took(_ scan: [Extra], _ running: [(pid_t, String, NSRunningApplication)]) {
        #if DEMO
        if posing { return }
        #endif
        guard ready, !lending else { return }
        let doc = switches.read()
        if let doc { owners = Dictionary(doc.entries.flatMap { e in e.covers.map { ($0, doc.owner(of: $0) ?? $0) } }, uniquingKeysWith: { a, _ in a }) }
        if unfolded { switches.restoreAll() }
        else if let doc {
            let keptOwners = Set(kept.compactMap(doc.owner(of:)))
            switches.apply(hidden: Set(doc.entries.filter { ($0.allowed || switches.ledger.contains($0.owner)) && !keptOwners.contains($0.owner) && ($0.owner != Pill.agent || access.quiet) }.map(\.owner)))
        }
        // What the switches say after that. With the older reading, an icon just given back looks like one the user hid.
        let now = switches.read() ?? doc
        let byPID = Dictionary(running.map { ($0.0, $0.2) }, uniquingKeysWith: { a, _ in a })
        // An app too busy to answer this time keeps the drop it had.
        let answered = Set(scan.map(\.pid))
        let quiet = extras.values.filter { !answered.contains($0.pid) && byPID[$0.pid] != nil }
        let all = (scan + quiet).filter { !switches.isUserHidden($0.bundleID, in: now) }
        let scanned = Set(all.map(\.pid))
        settled.formUnion(scanned)
        var unknown: [Extra] = []
        for (pid, id, app) in running where !settled.contains(pid) {
            guard let doc, let o = doc.owner(of: id), let e = doc.entries.first(where: { $0.owner == o }) else { continue }
            // It was allowed in the bar and had no icon there: it simply has none.
            if e.allowed { if app.launchDate.map({ -$0.timeIntervalSinceNow > 2.5 }) ?? true { settled.insert(pid) } }
            else if switches.ledger.contains(o) { unknown.append(Extra(bundleID: id, pid: pid, index: 0, title: nil)) }
        }
        var rows: [String: AppRow] = [:], beads: [Bead] = []
        extras = [:]
        for x in all {
            let app = byPID[x.pid], name = app?.localizedName ?? x.bundleID
            let image = app.map(Self.picture) ?? NSImage(named: NSImage.applicationIconName)!
            rows[x.bundleID] = AppRow(id: x.bundleID, name: name, icon: image)
            guard !isKept(x.bundleID) else { continue }
            let id = "\(x.bundleID)#\(x.index)"
            guard extras[id] == nil else { continue }
            extras[id] = x
            let t = x.title.flatMap { $0 == name || $0.count > 30 ? nil : $0 }
            beads.append(Bead(id: id, name: name, detail: t, icon: image))
        }
        // The icons there are now come first; there can be many more apps that are closed.
        let byName: (AppRow, AppRow) -> Bool = { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        apps = rows.values.sorted(by: byName) + closedRows(beside: Set(rows.keys), in: now).sorted(by: byName)
        let order = UserDefaults.standard.stringArray(forKey: "order") ?? []
        found = beads.sorted {
            let a = order.firstIndex(of: $0.id) ?? .max, b = order.firstIndex(of: $1.id) ?? .max
            return a != b ? a < b : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if panel.deck.isOpen { if panel.deck.tray.held == nil { load() } } else { icon.set(level: level) }
        #if VERIFY
        FileHandle.standardError.write("beads: \(found.map(\.id)) peek: \(unknown.map(\.bundleID))\n".data(using: .utf8)!)
        #endif
        if !unknown.isEmpty, !unfolded { peek(unknown) } else { check(after: 1.2) }
    }

    /// Apps Cloche hides, or was told to leave alone, whose icon can't be read now: most often because the app is closed.
    private func closedRows(beside shown: Set<String>, in doc: SwitchDocument?) -> [AppRow] {
        guard let doc else { return [] }
        var seen = Set(shown.map(owner))
        return switches.ledger.union(kept).sorted().compactMap { id in
            guard !id.hasPrefix("com.apple."), !switches.isUserHidden(id, in: doc), let url = Installed.find(id), seen.insert(owner(id)).inserted else { return nil }
            return AppRow(id: id, name: Installed.name(url), icon: Self.picture(at: url), open: Installed.isOpen(id))
        }
    }

    /// macOS ignores the switch while it is creating an icon (app start, wake, unlock) and only obeys a later change
    /// from on to off. So look at the real bar, and flip the switch again for anything still showing.
    private func check(after delay: Double) {
        checking?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self, ready, !unfolded, !lending else { return }
            #if DEMO
            if posing { return }
            #endif
            var hidden = extras.values.filter { !self.isKept($0.bundleID) }
            // With the capsule quiet, macOS puts a small icon in its place. That one is tucked away like any other.
            if access.quiet, let a = NSRunningApplication.runningApplications(withBundleIdentifier: Pill.agent).first {
                hidden.append(Extra(bundleID: Pill.agent, pid: a.processIdentifier, index: 0, title: nil))
            }
            Extras.queue.async {
                let drawn = Extras.drawn()
                DispatchQueue.main.async {
                    // A scan can finish after Show All, removal or a change to the alert setting.
                    guard self.ready, !self.unfolded else { return }
                    let left = Dictionary(hidden.filter { drawn.contains($0.pid) }.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a })
                    self.nudges = self.nudges.filter { left[$0.key] != nil }
                    let again = left.values.filter { self.nudges[$0.bundleID, default: 0] < 4 }
                    #if VERIFY
                    FileHandle.standardError.write("still drawn: \(left.keys.sorted()) nudges: \(self.nudges)\n".data(using: .utf8)!)
                    #endif
                    if left[Pill.agent] != nil, self.access.quiet, !self.switches.ledger.contains(Pill.agent) {
                        // macOS has to see the switch on before it takes notice of it going off.
                        if self.switches.adoptPill() { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.sync() } } else { self.sync() }
                    } else if !again.isEmpty { self.nudge(again) }
                }
            }
        }
        checking = job
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
    }

    private func nudge(_ list: [Extra]) {
        guard !lending, !unfolded, !panel.deck.isOpen else { return check(after: 3) }
        lending = true
        let turn = list.map { nudges[$0.bundleID, default: 0] }.max() ?? 0
        for x in list where nudges[x.bundleID, default: 0] > 0 { switches.mend(x.bundleID) }
        list.forEach { nudges[$0.bundleID, default: 0] += 1; _ = switches.lend($0.bundleID, true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8 + Double(turn)) { [weak self] in
            guard let self else { return }
            list.forEach { _ = self.switches.lend($0.bundleID, false) }
            lending = false
            check(after: 1.5)
        }
    }

    /// An app that started while hidden doesn't publish its icon until macOS has drawn it once. Let it, briefly.
    private func peek(_ list: [Extra]) {
        lending = true
        settled.formUnion(list.map(\.pid))
        list.forEach { _ = switches.lend($0.bundleID, true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            list.forEach { _ = self.switches.lend($0.bundleID, false) }
            lending = false
            sync()
        }
    }

    /// Puts the current icons on their card; those already there keep their place and speed.
    private func load() {
        let tray = panel.deck.tray, old = Dictionary(tray.beads.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        tray.beads = found.map { b in
            var b = b
            if let o = old[b.id] { b.pos = o.pos; b.vel = o.vel; b.scale = o.scale; b.scaleVel = o.scaleVel; b.target = o.target }
            else { b.pos = CGPoint(x: tray.field.midX, y: tray.field.minY - 30); b.scale = 0 }
            return b
        }
    }

    /// An app and its helpers can share one switch in macOS, so they are kept or hidden together.
    private func owner(_ id: String) -> String { owners[id] ?? id }
    func isKept(_ id: String) -> Bool { kept.contains(id) || kept.contains { owner($0) == owner(id) } }
    func keep(_ id: String, _ inBar: Bool) {
        if inBar { kept.insert(id) } else { kept = kept.filter { owner($0) != owner(id) } }
        UserDefaults.standard.set(kept.sorted(), forKey: "kept")
        sync()
    }
    private func saveOrder() {
        let ids = panel.deck.tray.beads.map(\.id)
        UserDefaults.standard.set(ids, forKey: "order")
        found.sort { (ids.firstIndex(of: $0.id) ?? .max) < (ids.firstIndex(of: $1.id) ?? .max) }
    }

    var style = Style.saved {
        didSet {
            guard style != oldValue else { return }
            UserDefaults.standard.set(style.rawValue, forKey: "style")
            panel.dismiss(); UserDefaults.standard.set(0, forKey: "opened")
            // The window redraws once the old look has gone.
            DispatchQueue.main.asyncAfter(deadline: .now() + (panel.isVisible ? 0.7 : 0)) { [self] in panel.deck.style = style }
        }
    }

    func previewBeads() -> [Bead] {
        if !found.isEmpty { return found }
        let quiet = candidates().filter { $0.2.activationPolicy == .accessory }
        let pool = quiet.count >= 4 ? quiet : candidates().filter { $0.2.activationPolicy != .prohibited }
        return pool.map { Bead(id: "\($0.1)#\($0.0)", name: $0.2.localizedName ?? $0.1, icon: Self.picture($0.2)) }
    }

    /// Helpers that live inside another app often have no icon of their own; borrow the outer app's.
    private static func picture(_ app: NSRunningApplication) -> NSImage {
        if let url = app.bundleURL, url.path.contains(".app/") { return picture(at: url) }
        return app.icon ?? NSImage(named: NSImage.applicationIconName)!
    }
    private static func picture(at url: URL) -> NSImage {
        let path = url.path, outer = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
        return NSWorkspace.shared.icon(forFile: outer ?? path)
    }

    // MARK: Opening

    @objc private func iconPressed() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true { return showMenu() }
        // The click that closed the deck is the same click that lands here.
        if Date().timeIntervalSince(panel.closedAt) < 0.3 { return }
        toggle(byMouse: true)
    }

    func toggle(byMouse: Bool = false, showing suit: Suit? = nil) {
        if panel.deck.isOpen { return panel.dismiss() }
        guard ready else { return showWindow() }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        load(); vitals.watch(true); access.watch(true); offerHint()
        // Someone new can reach into other apps: that card comes first.
        panel.open(from: anchor(on: screen, mouse: byMouse ? mouse : nil), on: screen, showing: suit ?? (access.fresh.isEmpty ? .icons : .access))
        icon.set(level: 0, gulp: -1.6)
        sync()
    }

    /// macOS draws the same icon on every display but only reports one of them; the distance from the right edge is shared.
    private func anchor(on screen: NSScreen, mouse: CGPoint?) -> CGPoint {
        var x = screen.frame.midX
        if let w = icon.item.button?.window, let home = w.screen ?? NSScreen.screens.first {
            x = screen.frame.maxX - (home.frame.maxX - w.frame.midX)
        }
        if let mouse, abs(mouse.x - x) > 22 { x = mouse.x }
        return CGPoint(x: x, y: screen.frame.maxY)
    }

    /// The first few times, one line on what the deck can do.
    private func offerHint() {
        let n = UserDefaults.standard.integer(forKey: "opened")
        UserDefaults.standard.set(n + 1, forKey: "opened")
        panel.deck.hint = n < 4 ? (panel.deck.style == .pane ? L("Click a tile to open it. Type to find an icon.") : L("Swipe or throw a card. Space lays them all out.")) : nil
    }

    // MARK: Straight to the source

    /// What can be done about an app that is using a lot. Quitting is a polite request: the app can still ask to save.
    private func offer(_ hog: Vitals.Hog, _ suit: Suit, at place: (NSView, CGPoint)) {
        guard let path = hog.path else { return go(to: suit) }
        let app = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == path }
        let menu = NSMenu()
        if let app {
            menu.addItem(Act(L("Show %@", hog.name)) { [weak self] in self?.panel.dismiss(); app.activate() })
            if app.bundleIdentifier != "com.apple.finder" {
                menu.addItem(Act(L("Quit %@", hog.name)) { [weak self] in
                    // macOS brings another app forward now. Stay, so the space it gives back can be seen.
                    self?.panel.patient = Date().addingTimeInterval(2.5)
                    app.terminate()
                    for wait in [0.6, 1.4, 2.4] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { if app.isTerminated, let p = self?.panel, p.deck.isOpen, !p.isKeyWindow { p.makeKey() } }
                    }
                })
            }
            menu.addItem(.separator())
        }
        menu.addItem(Act(L("See Everything in Activity Monitor")) { [weak self] in self?.go(to: suit) })
        chosen = nil
        popUp(menu, at: place)
    }

    private func offer(_ c: Access.Client, at place: (NSView, CGPoint)) {
        let menu = NSMenu()
        if access.quiet {
            if access.isNew(c) { menu.addItem(Act(L("Hide the Alert for %@", c.name)) { [weak self] in self?.access.trust(c, true) }) }
            else { menu.addItem(Act(L("Show the Alert for %@", c.name)) { [weak self] in self?.access.trust(c, false) }) }
            menu.addItem(.separator())
        }
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == c.id }), c.id != Bundle.main.bundleIdentifier {
            menu.addItem(Act(L("Quit %@", c.name)) { app.terminate() })
        }
        menu.addItem(Act(L("Change Access in System Settings")) { [weak self] in self?.go(to: .access) })
        chosen = nil
        popUp(menu, at: place)
    }

    /// The card's switch. Only a click on it gets here; nothing in Cloche turns it on by itself.
    private func flipQuiet() {
        let on = !access.quiet
        access.setQuiet(on) { [weak self] ok in
            guard let self else { return }
            if ok { watchPill(); nudges[Pill.agent] = nil; sync(); check(after: 1.5); return }
            guard on else { return }
            panel.dismiss()
            Pill.ask(access.clients.count) { [weak self] allowed in
                guard let self else { return }
                guard allowed else { return self.toggle(showing: .access) }
                access.setQuiet(true) { ok in
                    self.watchPill(); self.nudges[Pill.agent] = nil
                    if !ok { let a = NSAlert(); a.messageText = L("macOS didn’t let Cloche hide the alert"); a.informativeText = L("Nothing was changed. You can turn it off app by app in System Settings › Privacy & Security."); a.runModal() }
                    if !self.panel.deck.isOpen { self.toggle(showing: .access) }
                }
            }
        }
    }
    /// macOS makes its small icon again now and then, without telling anyone.
    private func watchPill() {
        pillWatch?.invalidate(); pillWatch = nil
        guard access.quiet else { return }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, !self.lending else { return }
            if self.nudges[Pill.agent, default: 0] >= 4 { self.nudges[Pill.agent] = 3 }      // keep trying, gently
            self.check(after: 0)
        } }
        t.tolerance = 1; RunLoop.main.add(t, forMode: .common); pillWatch = t
    }

    private func go(to suit: Suit) {
        panel.dismiss()
        guard suit != .storage else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!); return
        }
        guard suit != .access else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!); return
        }
        let id = "com.apple.ActivityMonitor", tab = [Suit.cpu: 0, .memory: 1, .network: 4][suit] ?? 0
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: .init()) { running, _ in
            guard let pid = running?.processIdentifier else { return }
            Extras.queue.async { Extras.chooseTab(tab, of: pid) }
        }
    }

    private func pick(_ bead: Bead, secondary: Bool) {
        guard let x = extras[bead.id] else { return }
        if secondary { return options(for: bead, x) }
        openInPlace(x)
    }

    /// The last resort: the menu's words, copied into a plain menu under Cloche's own icon.
    private func show(_ lines: [MenuLine]) {
        guard let b = icon.item.button else { return }
        let menu = NSMenu(); menu.autoenablesItems = false
        fill(menu, lines)
        chosen = nil
        popUp(menu, at: (b, NSPoint(x: 0, y: b.bounds.maxY + 6)))
        if let c = chosen { Extras.queue.async { _ = Extras.press(c.element) } }
    }
    private func popUp(_ menu: NSMenu, under id: String) { popUp(menu, at: panel.menuPoint(for: id)) }
    private func popUp(_ menu: NSMenu, at place: (NSView, CGPoint)) {
        let (view, point) = place
        panel.busy = true
        #if VERIFY
        openMenu = menu
        #endif
        for _ in 0..<2 {
            let start = Date()
            menu.popUp(positioning: nil, at: point, in: view)
            // Opening a menu from the background can be cancelled at once by macOS bringing Cloche forward. Once more, then.
            if chosen != nil || Date().timeIntervalSince(start) > 0.12 { break }
        }
        panel.busy = false
        if panel.deck.isOpen { panel.makeKey() }
    }
    private func fill(_ menu: NSMenu, _ lines: [MenuLine]) {
        for l in lines {
            if l.separator { menu.addItem(.separator()); continue }
            let i = LineItem(title: l.title, action: l.children.isEmpty ? #selector(choose(_:)) : nil, keyEquivalent: "")
            i.line = l; i.target = self; i.isEnabled = l.enabled; i.state = l.checked ? .on : .off
            if !l.children.isEmpty { let s = NSMenu(); s.autoenablesItems = false; fill(s, l.children); i.submenu = s }
            menu.addItem(i)
        }
    }
    @objc private func choose(_ i: LineItem) { chosen = i.line }

    /// Opens the app's own menu, popover or window, drawn by the app itself. Press the hidden icon; if it stays quiet,
    /// show it for a moment and press again.
    private func openInPlace(_ x: Extra) {
        panel.dismiss()
        let main = NSScreen.screens.first?.frame.maxY ?? 0
        let bars = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: main - $0.frame.maxY, width: $0.frame.width, height: 40) }
        let dome = icon.item.button?.window?.frame.midX ?? 0
        let hopeless = deaf.contains(x.bundleID)
        Extras.queue.async { [weak self] in
            if let ids = Extras.pressAndWatch(x) { return Extras.tuck(ids, of: x.pid, under: dome, within: bars) }
            if hopeless { return DispatchQueue.main.async { self?.openApp(x) } }
            let lent = DispatchQueue.main.sync { () -> Bool in
                guard let self else { return false }
                self.lending = true
                return self.switches.lend(x.bundleID, true)
            }
            var opened = false
            if lent, Extras.waitUntilDrawn(x, bars: bars), let ids = Extras.pressAndWatch(x) {
                opened = true
                Extras.tuck(ids, of: x.pid, under: dome, within: bars)
                Extras.waitUntilClosed(ids, pid: x.pid)
            }
            let copy = opened ? nil : Extras.menu(of: x)
            DispatchQueue.main.async {
                guard let self else { return }
                if lent { _ = self.switches.lend(x.bundleID, false) }
                self.lending = false
                if let copy { self.show(copy) } else if !opened { self.deaf.insert(x.bundleID); self.openApp(x) }
                self.sync()
            }
        }
    }

    /// Like a click in the Dock: brings the app forward and lets it reopen its window.
    private func openApp(_ x: Extra) {
        if let u = NSRunningApplication(processIdentifier: x.pid)?.bundleURL { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
    }

    private func options(for bead: Bead, _ x: Extra) {
        let menu = NSMenu()
        menu.addItem(Act(L("Keep in Menu Bar")) { [weak self] in self?.keep(x.bundleID, true) })
        menu.addItem(.separator())
        menu.addItem(Act(L("Open %@", bead.name)) { [weak self] in
            self?.panel.dismiss(); self?.openApp(x)
        })
        menu.addItem(Act(L("Quit %@", bead.name)) { NSRunningApplication(processIdentifier: x.pid)?.terminate() })
        chosen = nil
        popUp(menu, under: bead.id)
    }

    // MARK: Cloche's own menu and window

    private func showMenu() {
        panel.dismiss()
        let menu = NSMenu()
        if ready {
            menu.addItem(Act(unfolded ? L("Gather Icons") : L("Show All Icons")) { [weak self] in
                guard let self else { return }
                unfolded.toggle(); sync(); icon.set(level: level, gulp: unfolded ? -2 : 2)
            })
            menu.addItem(Act(L("Refresh Menu Bar")) {
                // macOS's menu bar process sometimes stops following its own switches; it restarts by itself.
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/killall"); p.arguments = ["MenuBarAgent"]; try? p.run()
            })
        }
        menu.addItem(Act(ready ? L("Settings…") : L("Finish Setup…")) { [weak self] in self?.showWindow() })
        menu.addItem(.separator())
        menu.addItem(Act(L("Quit Cloche")) { NSApp.terminate(nil) })
        // As the icon's own menu, macOS lets go of the icon when it closes. Popped up by hand, the icon stayed lit and missed the next click.
        icon.item.menu = menu
        icon.item.button?.performClick(nil)
        icon.item.menu = nil
    }

    /// Setup and settings differ in height; without this the taller one runs off a laptop's screen.
    func recentre() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let w = self?.window, w.isVisible, let s = w.screen?.visibleFrame else { return }
            w.setFrameOrigin(NSPoint(x: min(max(w.frame.minX, s.minX), s.maxX - w.frame.width), y: max(s.minY, s.midY - w.frame.height / 2)))
        }
    }
    func showWindow() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
            w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden; w.title = "Cloche"
            w.isReleasedWhenClosed = false; w.isMovableByWindowBackground = true
            let host = NSHostingController(rootView: SetupView(cloche: self).ignoresSafeArea())
            host.safeAreaRegions = []
            host.sizingOptions = [.preferredContentSize]
            w.contentViewController = host
            w.setContentSize(host.sizeThatFits(in: NSSize(width: 520, height: 2000)))
            window = w
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.vitals.watch(self?.panel.deck.isOpen == true); self?.access.watch(self?.panel.deck.isOpen == true) }
            }
        }
        checkAccess(); if ready { sync() }
        vitals.watch(true); access.watch(true)
        window?.center()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func registerHotKey() {
        var ref: EventHotKeyRef?
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            guard let me else { return noErr }
            let cloche = Unmanaged<Cloche>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { cloche.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x434C4F43, id: 1), GetApplicationEventTarget(), 0, &ref)
    }

    #if VERIFY
    @ObservationIgnored private var openMenu: NSMenu? { get { Self.shown } set { Self.shown = newValue } }
    private static var shown: NSMenu?
    /// Test build only. Reports how each icon would open; menu titles are counted, never written down.
    func verify() async {
        func say(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }
        if CommandLine.arguments.contains("remove") {
            try? await Task.sleep(for: .seconds(6)); say("before: ledger \(switches.ledger.count), capsule list \(Pill.saved()?.count ?? -1)")
            atexit { print("LEFT"); fflush(stdout) }
            return remove()
        }
        for _ in 0..<20 where found.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
        try? await Task.sleep(for: .seconds(2))
        let doc = switches.read(), all = NSWorkspace.shared.runningApplications.compactMap { a in a.bundleIdentifier.map { (a.processIdentifier, $0, a) } }
        say("ready \(ready) beads \(found.count) ledger \(switches.ledger.count)")
        let scan = await withCheckedContinuation { c in Extras.queue.async { c.resume(returning: Extras.scan(all.map { ($0.0, $0.1) })) } }
        for x in scan {
            let r: (Int, CGRect?) = await withCheckedContinuation { c in Extras.queue.async {
                let e = Extras.elements(x.pid); c.resume(returning: (Extras.menu(of: x)?.count ?? -1, e.indices.contains(x.index) ? Extras.frame(e[x.index]) : nil)) } }
            let owners = doc?.entries.filter { $0.covers.contains(x.bundleID) }.map { "\($0.owner)=\($0.allowed)" } ?? []
            say("\(x.bundleID)#\(x.index) bead=\(extras["\(x.bundleID)#\(x.index)"] != nil) menuLines=\(r.0) frame=\(r.1.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))" } ?? "-") entries=\(owners)")
        }
        say("beads without a scanned icon: \(found.map(\.id).filter { id in !scan.contains { "\($0.bundleID)#\($0.index)" == id } })")
        say("odd entries: \(doc?.oddities ?? [])")
        func slots() async -> [String] { let d = await withCheckedContinuation { c in Extras.queue.async { c.resume(returning: Extras.drawn()) } }
            return d.compactMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }.sorted() }
        say("drawn: \(await slots())")
        toggle(); say("OPEN"); try? await Task.sleep(for: .seconds(3.5)); say("deck open \(panel.deck.isOpen)"); panel.dismiss()
        try? await Task.sleep(for: .seconds(1))
        say("settings list: \(apps.count) rows, \(apps.filter(\.open).count) open, repeated \(apps.count - Set(apps.map(\.id)).count)")
        for id in CommandLine.arguments.dropFirst() where apps.contains(where: { $0.id == id }) {
            let was = isKept(id)
            for on in [true, false] {
                keep(id, on); let t = Date(); var seen = false
                while Date().timeIntervalSince(t) < 12 { try? await Task.sleep(for: .milliseconds(300)); seen = await slots().contains(id); if seen == on { break } }
                say("\(id) \(on ? "left in the bar" : "hidden again"): \(seen == on ? "ok" : "NO") after \(String(format: "%.1f", Date().timeIntervalSince(t))) s, in list \(apps.contains { $0.id == id })")
                try? await Task.sleep(for: .seconds(2))
            }
            if was { keep(id, true) }
        }
        for x in scan where CommandLine.arguments.contains("press:" + x.bundleID) {
            func look() -> [CGWindowID: String] {
                let w = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                return Dictionary(w.filter { $0[kCGWindowOwnerPID as String] as? pid_t == x.pid }.map { i in
                    let b = i[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                    return (i[kCGWindowNumber as String] as? CGWindowID ?? 0, "layer \(i[kCGWindowLayer as String] ?? "?") at \(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) size \(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0))") }, uniquingKeysWith: { a, _ in a })
            }
            let before = look(), t = Date()
            let real = CommandLine.arguments.contains("real")
            if real { lending = true; _ = switches.lend(x.bundleID, true); try? await Task.sleep(for: .seconds(2))
                Extras.queue.async { let e = Extras.elements(x.pid); if e.indices.contains(x.index) { _ = Extras.press(e[x.index]) } }
            } else { openInPlace(x) }
            var new: [CGWindowID: String] = [:]
            while Date().timeIntervalSince(t) < 7 { try? await Task.sleep(for: .milliseconds(150)); new = look().filter { before[$0.key] == nil }; if !new.isEmpty { break } }
            let after = Date().timeIntervalSince(t), borrowed = lending
            try? await Task.sleep(for: .milliseconds(700))
            let kinds = await withCheckedContinuation { c in DispatchQueue.global().async { let e = Extras.elements(x.pid)
                c.resume(returning: e.indices.contains(x.index) ? Extras.kids(e[x.index]).map { "\(Extras.text($0, kAXRoleAttribute) ?? "?")(\(Extras.kids($0).count))" } : []) } }
            say("windows before \(before.values.sorted()) now \(look().values.sorted())")
            say("press \(x.bundleID): \(new.isEmpty ? "no window" : new.values.sorted().joined(separator: "; ")) after \(String(format: "%.1f", after)) s, icon borrowed \(borrowed), in front \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"), under the icon \(kinds)")
            try? await Task.sleep(for: .seconds(1.2))
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.postToPid(x.pid) }
            if real { _ = switches.lend(x.bundleID, false); lending = false }
            try? await Task.sleep(for: .seconds(2)); say("  still open after escape: \(look().filter { new[$0.key] != nil }.count)")
        }
        say("drawn at the end: \(await slots())")
        try? await Task.sleep(for: .seconds(1)); say("DONE")
    }
    #endif

    #if DEMO
    /// Test build only: a deck with the running apps, nothing read or changed.
    func demo(at x: CGFloat, screen: NSScreen) -> DeckPanel {
        found = Array(previewBeads().prefix(7))
        load(); vitals.watch(true); access.watch(true); offerHint()
        panel.open(from: CGPoint(x: x, y: screen.frame.maxY), on: screen)
        return panel
    }
    /// As if these apps had an icon just now. The switches are the test's own.
    func demoTook(_ ids: [String]) {
        trusted = true; folder = true; lending = false
        took(ids.enumerated().map { Extra(bundleID: $1, pid: pid_t(-10 - $0), index: 0, title: nil) }, [])
    }
    func demoClose() { panel.dismiss() }
    func demoStyle(_ s: Style) { panel.deck.style = s }
    /// Shows the settings as they look once Cloche is set up.
    private var posing: Bool { get { Self.pose } set { Self.pose = newValue } }
    private static var pose = false
    func demoReady(_ s: Style) { posing = true; defer { recentre() }; trusted = true; folder = true; style = s; apps = previewBeads().prefix(6).enumerated().map { AppRow(id: $1.id, name: $1.name, icon: $1.icon, open: $0 != 1) } }
    #endif
}

private final class LineItem: NSMenuItem { var line: MenuLine? }
private final class Act: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) { self.run = run; super.init(title: title, action: #selector(go), keyEquivalent: ""); target = self }
    required init(coder: NSCoder) { fatalError() }
    @objc private func go() { run() }
}
