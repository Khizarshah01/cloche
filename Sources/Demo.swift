#if DEMO
import SwiftUI
import ScreenCaptureKit
@MainActor enum Demo {
    /// Pictures land in build/shots of the folder the test is started from.
    static let dir: String = {
        let d = FileManager.default.currentDirectoryPath + "/build/shots/"
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true); return d
    }()
    static var region = CGRect.zero
    /// Waits for the picture to be taken, so nothing on screen has moved on by then.
    static var subject: NSView?
    static func shot(_ n: String) async {
        if DeckPanel.dark, let v = subject {
            v.layoutSubtreeIfNeeded()
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return print("no picture", n) }
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + n + ".png")); return
        }
        if DeckPanel.behind {
            // Only the test's own windows, as macOS would show them, whatever lies in front.
            let mine = Set(NSApp.windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
            guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), let d = all.displays.first(where: { $0.frame.contains(CGPoint(x: region.midX, y: region.midY)) }) else { return print("no picture", n) }
            let c = SCStreamConfiguration(); c.sourceRect = region.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY); c.width = Int(region.width); c.height = Int(region.height); c.showsCursor = false
            guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, including: all.windows.filter { mine.contains($0.windowID) }), configuration: c) else { return print("no picture", n) }
            try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + n + ".png")); return
        }
        let r = region, p = Process(); p.launchPath = "/usr/sbin/screencapture"
        p.arguments = ["-x", "-R\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))", dir + n + ".png"]
        await withCheckedContinuation { c in p.terminationHandler = { _ in c.resume() }; try? p.run() }
    }
    static func wait(_ t: Double) async { try? await Task.sleep(for: .seconds(t)) }
    static func start(_ cloche: Cloche) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setvbuf(stdout, nil, _IOLBF, 0)
        DeckPanel.dark = CGDisplayIsAsleep(CGMainDisplayID()) != 0; if DeckPanel.dark { print("the display is off: own clock, off-screen pictures") }
        if CommandLine.arguments.dropFirst().first == "cleanup" { cleanupTest(cloche); exit(0) }
        if CommandLine.arguments.dropFirst().first == "moves" { selfTest() }
        if CommandLine.arguments.dropFirst().first == "leave" { leaveTest(); return }
        Task { @MainActor in
            await wait(0.8)
            let one = [Screens.Screen(id: 1, name: "LG UltraFine", level: 0.72)], two = [Screens.Screen(id: 2, name: "Built-in Display", builtIn: true, level: 0.84), Screens.Screen(id: 1, name: "LG UltraFine", level: 0.4)]
            let three = two + [Screens.Screen(id: 3, name: "Studio Display", level: 0.6)]
            cloche.screens.pretend(one)
            if CommandLine.arguments.contains("--button"), let w = NSApp.windows.first(where: { $0.title == "Cloche" && $0.frame.width > 400 }) {
                await wait(0.7)
                func press(_ t: NSEvent.EventType) { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: 435, y: w.frame.height - 399), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
                press(.leftMouseDown); await wait(0.1); press(.leftMouseUp); await wait(2)
                let panel = NSApp.windows.compactMap { $0 as? NSOpenPanel }.first
                print("picker shown:", panel?.isVisible ?? false, "at", panel?.directoryURL?.path ?? "-", "| button:", panel?.prompt ?? "-")
                panel?.cancel(nil); await wait(0.3); exit(0)
            }
            let s = NSScreen.screens.last!, main = NSScreen.screens[0].frame.maxY
            let bg = NSWindow(contentRect: NSRect(x: s.frame.minX, y: s.frame.maxY - 660, width: s.frame.width, height: 630), styleMask: .borderless, backing: .buffered, defer: false)
            bg.contentView = NSHostingView(rootView: Backdrop()); bg.level = DeckPanel.behind ? DeckPanel.low : .floating; bg.ignoresMouseEvents = DeckPanel.behind; bg.orderFrontRegardless()
            let x = s.frame.minX + 1150
            DeckPanel.stubborn = true
            let part = CommandLine.arguments.dropFirst().first ?? "faces"
            if part == "settings" { settingsTest(cloche); exit(0) }
            if part == "setup" || part == "setuppane", let w = NSApp.windows.first(where: { $0.title == "Cloche" && $0.frame.width > 400 }) {
                w.level = .floating; w.setFrameOrigin(NSPoint(x: s.frame.minX + 40, y: s.frame.minY + 200)); if part == "setup" { await wait(0.5); let f = w.frame; region = CGRect(x: f.minX, y: main - f.maxY, width: f.width, height: f.height); subject = w.contentView; await shot("steps") }; w.level = .floating + 1; cloche.demoReady(part == "setuppane" ? .pane : .deck); await wait(2.2); subject = w.contentView
                let f = w.frame; region = CGRect(x: f.minX, y: main - f.maxY, width: f.width, height: f.height); await shot(part); exit(0)
            }
            if part.hasPrefix("pane") || part == "deck" || part == "display" { cloche.demoStyle(part.hasPrefix("pane") ? .pane : .deck); if let p = CommandLine.arguments.last, let i = NSImage(contentsOfFile: p) { let v = NSImageView(frame: bg.contentView!.bounds); v.image = i; v.imageScaling = .scaleAxesIndependently; bg.contentView = v } } else { cloche.demoStyle(.deck) }
            if part == "alerts" { await alertsTest(cloche.access); exit(0) }
            if part == "still" { await wait(0.8); await stillTest(cloche, x, s); exit(0) }
            await wait(2.4)
            if part == "motion" { DeckPanel.pace = 0.07 }
            let panel = cloche.demo(at: x, screen: s), deck = panel.deck
            subject = panel.contentView
            let f = panel.frame; region = CGRect(x: f.minX, y: main - f.maxY, width: f.width, height: f.height)
            @MainActor func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: deck.rest.x - 144 + x, y: deck.rest.y - 178 + y) }
            switch part {
            case "faces":
                await wait(1.4); await shot("icons"); deck.hover(at(84, 200)); await wait(0.6); await shot("icons_h"); deck.hover(nil)
                for (c, n, p) in [(Suit.storage, "storage", at(190, 215)), (.memory, "memory", at(100, 285)), (.cpu, "cpu", at(100, 246)), (.network, "network", at(256, 190)), (.access, "access", at(52, 194))] {
                    deck.show(c); await wait(1.3); await shot(n); deck.hover(p); await wait(0.45); await shot(n + "_h"); deck.hover(nil)
                }
            case "deck": await wait(1.6); await shot("deck")
            case "display":
                await wait(5); deck.show(.display); await wait(1.6); await shot("display")
                deck.hover(at(150, 225)); await wait(0.5); await shot("display_h"); deck.hover(nil)
                deck.dimmer.held = 1; deck.hover(at(290, 225)); cloche.screens.set(1, deck.dimmer.move(70 + 236, of: 236)); await wait(0.5); await shot("display_end"); deck.dimmer.letGo()
                deck.hover(at(144, 305)); cloche.screens.pretend([.init(id: 1, name: "LG UltraFine", level: 0.03)]); await wait(0.5); await shot("display_dark"); deck.hover(nil)
                cloche.screens.pretend(two); await wait(0.5); await shot("display_two"); cloche.screens.pretend(three); await wait(0.5); await shot("display_three")
                cloche.screens.pretend([]); await wait(0.5); await shot("display_none")
                cloche.screens.pretend(one); deck.spread(true); await wait(1.6); await shot("display_hand")
            case "panedisplay":
                let p = deck.pane
                @MainActor func to(_ q: CGPoint) { deck.hover(CGPoint(x: p.home.x + q.x, y: p.home.y + q.y)) }
                deck.access.pretend(someApps, known: Set(someApps.map(\.id)), quiet: false)
                await wait(6); await shot("pd_one"); let l = PaneMap.line(0, p.rows); to(CGPoint(x: l.minX + l.width * 0.45, y: l.midY)); await wait(0.5); await shot("pd_hover")
                let o = PaneMap.off(p.rows); to(CGPoint(x: o.midX, y: o.midY)); await wait(0.5); await shot("pd_off"); deck.hover(nil)
                p.focus = .cpu; await wait(1.1); await shot("pd_cpu"); p.focus = nil
                cloche.screens.pretend(two); await wait(1.1); let m = PaneMap.line(1, p.rows); to(CGPoint(x: m.midX, y: m.midY)); await wait(0.5); await shot("pd_two"); deck.hover(nil)
                cloche.screens.pretend([]); await wait(1.1); await shot("pd_none"); cloche.screens.pretend(one); await wait(1.1); await shot("pd_last")
            case "pane", "panewhite":
                let p = deck.pane, k = part == "pane" ? "p" : "w"
                @MainActor func on(_ r: CGRect) -> CGPoint { CGPoint(x: p.home.x + r.midX, y: p.home.y + r.midY) }
                deck.access.pretend(someApps, known: Set(someApps.map(\.id)), quiet: false)
                await wait(2); await shot(k + "_over")
                deck.hover(CGPoint(x: p.home.x + deck.tray.beads[2].target.x, y: p.home.y + deck.tray.beads[2].target.y)); await wait(0.5); await shot(k + "_icon")
                for (i, q) in [CGPoint(x: 90, y: 200), CGPoint(x: 285, y: 150), CGPoint(x: 180, y: 360)].enumerated() { deck.hover(CGPoint(x: p.home.x + q.x, y: p.home.y + q.y)); await wait(0.35); await shot(k + "_c\(i)") }
                deck.hover(nil)
                for s in [Suit.memory, .cpu, .storage, .network, .access] { p.focus = s; await wait(1.1)
                    let r = s == .access ? CGRect(origin: Posts.center(1, someApps.count, in: PaneMap.posts), size: .zero) : PaneMap.row(s, 1); if s != .storage, s != .network { deck.hover(CGPoint(x: p.home.x + PaneMap.pad + r.midX, y: p.home.y + PaneMap.top(p.rows) + r.midY)) }
                    await wait(0.4); await shot(k + "_\(s.name)"); deck.hover(nil) }
            case "panemotion":
                DeckPanel.pace = 0.06; cloche.demoClose(); DeckPanel.pace = 1; await wait(0.9); DeckPanel.pace = 0.05
                _ = cloche.demo(at: x, screen: s); for i in 0..<5 { await wait(0.9); await shot("pm\(i)") }
                DeckPanel.pace = 1; await wait(1.4); DeckPanel.pace = 0.06; deck.pane.focus = .cpu; for i in 5..<8 { await wait(0.9); await shot("pm\(i)") }
            case "panemoves": await paneMoves(panel)
            case "motion":
                for i in 0..<4 { await wait(0.85); await shot("open\(i)") }
                DeckPanel.pace = 1; await wait(1); DeckPanel.pace = 0.08; deck.flip()
                for i in 0..<4 { await wait(0.75); await shot("flip\(i)") }
                DeckPanel.pace = 1; await wait(0.5); deck.spread(true); await wait(1.5); await shot("hand")
                deck.hover(CGPoint(x: deck.handCenter + 201, y: deck.rest.y)); await wait(0.5); await shot("hand_h")
                deck.hover(nil); deck.spread(false); await wait(0.5); DeckPanel.pace = 0.07; cloche.demoClose()
                for i in 0..<2 { await wait(0.9); await shot("close\(i)") }
            case "bad":
                await wait(2.2)
                deck.vitals.pretend(.stuck, load: 0.93, heat: .serious, pressure: 4, signal: -66)
                deck.show(.cpu); await wait(1.4); await shot("bad_cpu"); deck.show(.memory); await wait(1.4); await shot("bad_memory"); deck.show(.network); await wait(1.4); await shot("bad_net1")
                deck.vitals.pretend(.unplugged, load: 0.5, heat: .fair, pressure: 2, signal: nil); await wait(0.6); await shot("bad_net2")
                deck.vitals.pretend(.online(ms: 180), load: 0.5, heat: .fair, pressure: 2, signal: -78); await wait(0.6); await shot("bad_net3")
                deck.vitals.pretend(.online(ms: 180), load: 0.5, heat: .fair, pressure: 2, signal: -78, test: 1240); await wait(0.6); await shot("bad_net4")
            case "access":
                await wait(1.4); deck.show(.access); await wait(1.5); let real = deck.access.clients; await shot("access"); print("clients:", real.map { "\($0.name) listens=\($0.listens) reached=\($0.reached.count) last=\(Int($0.last))s" })
                for i in real.indices { deck.hover(at(Posts.center(i, real.count).x, Posts.center(i, real.count).y)); await wait(0.35); if i < 3 { await shot("access_h\(i)") } }
                deck.hover(nil)
                let odd = Access.Client(id: "x.new", name: "Unknown Helper", path: "/System/Applications/Chess.app", reached: ["Safari", "Mail"], last: 20)
                deck.access.pretend(real + [odd], known: Set(real.map(\.id)), quiet: true); await wait(0.5); await shot("access_new")
                deck.access.pretend(real, known: Set(real.map(\.id)), quiet: true); await wait(0.5); await shot("access_quiet")
                let many = (0..<14).map { i in Access.Client(id: "m\(i)", name: "App \(i)", path: real[i % real.count].path, listens: i % 4 == 0, reached: (0..<(i * 4)).map { "T\($0)" }, last: 400) }
                deck.access.pretend(many, known: [], quiet: false); await wait(0.5); await shot("access_many")
                deck.access.pretend([], known: [], quiet: false); await wait(0.5); await shot("access_none")
                deck.spread(true); deck.access.pretend(real, known: [], quiet: false); await wait(1.5); await shot("hand")
            case "speed":
                await wait(1.4); deck.show(.network); await wait(2); deck.vitals.testSpeed(); await wait(4); await shot("test_mid")
                for _ in 0..<40 where deck.vitals.testing { await wait(0.4) }; await wait(0.8); await shot("test_done"); print("measured", deck.vitals.speed?.mbps ?? -1, "Mbps; reach", deck.vitals.reach)
            case "moves": await moves(panel, at)
            case "idle":
                await wait(3); func used() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
                let a = used(); await wait(5); let b = used(); cloche.demoClose(); await wait(1); cloche.vitals.watch(false); let c = used(); await wait(6)
                print(String(format: "open and still %.1f%% of a core, closed %.2f%%", (b - a) * 20, (used() - c) / 6 * 100))
            default: break
            }
            exit(0)
        }
    }
    /// Sends real mouse, wheel and key events to the deck's window and checks where each one leads.
    static func moves(_ panel: DeckPanel, _ at: (CGFloat, CGFloat) -> CGPoint) async {
        let deck = panel.deck; var bad = 0, went: [Suit] = [], apps: [String] = [], speeds = 0, picked: [String] = [], kept: [String] = [], settings = 0
        panel.onGo = { went.append($0) }; panel.onApp = { h, s, _ in apps.append("\(s.name) \(h.name)") }; panel.onSpeed = { speeds += 1 }; panel.onPick = { b, _ in picked.append(b.id) }; panel.onRelease = { kept.append($0.id) }; panel.onSettings = { settings += 1 }
        func ok(_ n: String, _ c: Bool) { if !c { bad += 1 }; print(c ? "pass" : "FAIL", n) }
        func mouse(_ t: NSEvent.EventType, _ p: CGPoint) { panel.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: panel.frame.height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func click(_ p: CGPoint) { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p) }
        func drag(_ a: CGPoint, _ b: CGPoint, _ steps: Int = 10) async { mouse(.leftMouseDown, a); for i in 1...steps { let t = CGFloat(i) / CGFloat(steps); mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); await wait(0.012) }; mouse(.leftMouseUp, b) }
        func key(_ c: UInt16, _ s: String) { panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c)!) }
        await wait(1.3)
        let first = deck.tray.beads[0].id
        click(at(54, 200)); ok("click an icon picks it", picked == [first])
        click(at(256, 32)); ok("settings button", settings == 1)
        await drag(at(54, 200), at(114, 200)); ok("drag reorders icons", deck.tray.beads[1].id == first && deck.isOpen); await wait(0.3)
        await drag(at(114, 200), CGPoint(x: at(114, 0).x, y: deck.top - 6)); ok("drag to the bar keeps it there", kept == [first]); await wait(0.3)
        key(5, "g"); ok("typing searches", deck.tray.query == "g"); key(53, "\u{1b}"); ok("escape clears the search", deck.tray.query == "" && deck.isOpen)
        await drag(at(140, 110), at(-20, 120)); ok("throw left brings Storage", deck.front == .storage); await wait(0.7)
        click(at(140, 250)); ok("click a card goes to its source", went == [.storage])
        await drag(at(140, 110), at(160, 112)); ok("a small nudge springs back", deck.front == .storage && !deck.isSpread); await wait(0.4)
        await drag(at(140, 110), at(145, 260)); ok("pull down lays them out", deck.isSpread); await wait(0.9)
        click(deck.global(CGPoint(x: 150, y: 90), deck[.cpu])); ok("click CPU in the hand", went.last == .cpu)
        click(deck.global(CGPoint(x: 150, y: 193), deck[.cpu])); ok("click an app in the hand", apps == ["\(Suit.cpu.name) " + (deck.vitals.busiest.first?.name ?? "?")])
        key(53, "\u{1b}"); ok("escape stacks them", !deck.isSpread && deck.isOpen); await wait(0.6)
        for i in [4, 2, 5, 0, 3, 1] { click(CGPoint(x: deck.tabX(i), y: deck.tabsY)); await wait(0.75); ok("tab \(i + 1)", deck.front.rawValue == i) }
        click(at(300, 190)); await wait(0.4); ok("click a peeking edge", deck.front != .storage); await wait(0.4)
        key(20, "3"); await wait(0.7); ok("key 3 shows Memory", deck.front == .memory); key(36, "\r"); ok("return opens it", went.last == .memory)
        click(at(140, 253)); ok("click the biggest app", apps.last == "\(Suit.memory.name) " + (deck.vitals.biggest.first?.name ?? "?")); let n = went.count
        click(at(144, 147)); ok("click the ring goes to Memory", went.count == n + 1)
        key(23, "5"); await wait(0.8); click(at(144, 305)); ok("speed button", speeds == 1 && went.count == n + 1); key(20, "3"); await wait(0.8)
        key(124, ""); await wait(0.6); ok("right arrow", deck.front == .cpu); key(123, ""); await wait(0.6); ok("left arrow", deck.front == .memory)
        key(49, " "); ok("space lays out", deck.isSpread); key(49, " "); ok("space stacks", !deck.isSpread); await wait(0.6)
        key(18, "1"); await wait(0.7); key(125, ""); ok("down arrow enters the icons", deck.tray.focus != nil); key(36, "\r"); ok("return opens an icon", picked.count == 2)
        for _ in 0..<Suit.count * 2 { deck.flip(); await wait(0.02) }; await wait(1); ok("fast flipping settles", deck.cards.allSatisfy { abs($0.pos.x - deck.rest.x) < 107 } && deck.front == .icons)
        var met: [String] = [], quiets = 0; panel.onClient = { c, _ in met.append(c.id) }; panel.onQuiet = { quiets += 1 }
        key(22, "6"); await wait(0.9); ok("key 6 shows Access", deck.front == .access)
        deck.access.pretend(someApps, known: Set(someApps.map(\.id)), quiet: false); await wait(0.2)
        let posts = Posts.shown(deck.access), q = Posts.center(1, posts.count), m = went.count
        click(at(q.x, q.y)); ok("click an app with access", met == [posts[1].id])
        click(at(144, 305)); ok("capsule switch", quiets == 1 && went.count == m)
        click(at(140, 80)); ok("click the card opens its settings", went.last == .access)
        var offs = 0; panel.onOff = { offs += 1 }
        func light() -> Double { deck.screens.list[0].level ?? -1 }
        key(26, "7"); await wait(0.9); ok("key 7 shows Display", deck.front == .display); let w = went.count
        click(at(26 + 118, 220)); ok("click the scale sets the light", abs(light() - 0.5) < 0.03 && went.count == w)
        await drag(at(144, 220), at(203, 224)); ok("drag changes the light, not the card", abs(light() - 0.75) < 0.03 && deck.front == .display && deck.grab == nil)
        await drag(at(203, 220), at(-60, 220)); ok("pulled past the end stays at nothing", light() == 0 && deck.front == .display && deck.dimmer.held == nil)
        click(at(144, 305)); ok("the moon turns the screen off", offs == 1 && went.count == w)
        click(at(140, 80)); ok("click the card opens Displays", went.last == .display)
        await drag(at(140, 40), at(142, -90)); ok("push up closes", !deck.isOpen); await wait(0.8); ok("window is gone", !panel.isVisible)
        print(bad == 0 ? "ALL MOVES PASSED" : "\(bad) FAILED")
    }
    /// Moves, trashes and deletes a made-up app and sees when Cloche would leave.
    static func leaveTest() {
        let f = FileManager.default, root = f.temporaryDirectory.appendingPathComponent("cloche-leave-\(getpid())"), trash = root.appendingPathComponent(".Trash")
        try! f.createDirectory(at: trash, withIntermediateDirectories: true)
        var seen: Set<String> = [], homes: [Home] = []
        func make(_ n: String) -> URL { let u = root.appendingPathComponent(n + ".app"); try! f.createDirectory(at: u.appendingPathComponent("Contents"), withIntermediateDirectories: true); homes.append(Home(u) { seen.insert(n) }); return u }
        let still = make("still"), moved = make("moved"), binned = make("binned"), deleted = make("deleted")
        try! f.moveItem(at: moved, to: root.appendingPathComponent("elsewhere.app")); try! f.moveItem(at: binned, to: trash.appendingPathComponent("binned.app")); try! f.removeItem(at: deleted)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            print(seen == ["binned", "deleted"] && f.fileExists(atPath: still.path) ? "LEAVE PASSED" : "FAIL leave: \(seen.sorted())"); _ = homes; try? f.removeItem(at: root); exit(0)
        }
    }
    static let someApps: [Access.Client] = {
        var list: [Access.Client] = []
        for (i, n) in ["Calculator", "Notes", "Calendar", "Music", "Maps", "Mail"].enumerated() {
            var c = Access.Client(id: "x.\(n)", name: n, path: "/System/Applications/\(n).app")
            c.listens = i == 0; c.last = Double(i) * 300; c.reached = (0..<(i * 5)).map { "App \($0)" }
            list.append(c)
        }
        return list
    }()
    /// The same, for the pane.
    static func paneMoves(_ panel: DeckPanel) async {
        let deck = panel.deck, p = deck.pane; var bad = 0, went: [Suit] = [], apps: [String] = [], speeds = 0, quiets = 0, met: [String] = [], picked: [String] = [], kept: [String] = [], settings = 0
        panel.onGo = { went.append($0) }; panel.onApp = { h, s, _ in apps.append("\(s.name) \(h.name)") }; panel.onSpeed = { speeds += 1 }; panel.onQuiet = { quiets += 1 }; panel.onClient = { c, _ in met.append(c.id) }
        panel.onPick = { b, _ in picked.append(b.id) }; panel.onRelease = { kept.append($0.id) }; panel.onSettings = { settings += 1 }
        func ok(_ n: String, _ c: Bool) { if !c { bad += 1 }; print(c ? "pass" : "FAIL", n) }
        func mouse(_ t: NSEvent.EventType, _ q: CGPoint) { panel.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: q.x, y: panel.frame.height - q.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        func on(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: p.home.x + x, y: p.home.y + y) }
        func click(_ x: CGFloat, _ y: CGFloat) { mouse(.leftMouseDown, on(x, y)); mouse(.leftMouseUp, on(x, y)) }
        func inside(_ r: CGRect) { click(PaneMap.pad + r.midX, PaneMap.top(p.rows) + r.midY) }
        func drag(_ a: CGPoint, _ b: CGPoint) async { mouse(.leftMouseDown, a); for i in 1...10 { let t = CGFloat(i) / 10; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); await wait(0.012) }; mouse(.leftMouseUp, b) }
        func key(_ c: UInt16, _ s: String) { panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: c)!) }
        func tile(_ s: Suit) { let r = PaneMap.place(s, focus: p.focus, rows: p.rows).0; click(r.midX, r.midY) }
        await wait(1.6); deck.access.pretend(someApps, known: Set(someApps.map(\.id)), quiet: false)
        let b = deck.tray.beads; ok("the sheet has settled", p.sheet == p.full && p.content == 1)
        click(b[0].target.x, b[0].target.y); ok("click an icon picks it", picked == [b[0].id])
        await drag(on(b[0].target.x, b[0].target.y), on(b[1].target.x, b[1].target.y)); ok("drag reorders icons", deck.tray.beads[1].id == b[0].id); await wait(0.3)
        let t = deck.tray.beads[1].target; await drag(on(t.x, t.y), CGPoint(x: on(t.x, 0).x, y: deck.top - 6)); ok("drag to the bar keeps it there", kept == [b[0].id]); await wait(0.3)
        let g = PaneMap.settings(p.rows); click(g.midX, g.midY); ok("settings button", settings == 1)
        var offs = 0; panel.onOff = { offs += 1 }
        let scale = PaneMap.line(0, p.rows), o = PaneMap.off(p.rows); click(scale.midX, scale.midY); ok("click the scale sets the light", abs((deck.screens.list[0].level ?? -1) - 0.5) < 0.03 && p.focus == nil)
        await drag(on(scale.midX, scale.midY), on(scale.maxX + 60, scale.midY)); ok("drag to full light", deck.screens.list[0].level == 1 && p.focus == nil && deck.dimmer.held == nil)
        click(o.midX, o.midY); ok("the moon turns the screen off", offs == 1 && p.focus == nil)
        for s in [Suit.memory, .cpu, .storage, .network, .access] { tile(s); ok("\(s.name) opens", p.focus == s); await wait(0.5); inside(PaneMap.back); ok("\(s.name) folds back", p.focus == nil && went.isEmpty); await wait(0.3) }
        tile(.cpu); await wait(0.6); tile(.memory); ok("a dock chip swaps to its tile", p.focus == .memory); await wait(1.1)
        ok("tiles land where they belong", p.tiles.allSatisfy { $0.frame == PaneMap.place($0.suit, focus: p.focus, rows: p.rows).0 })
        inside(PaneMap.row(.memory, 0)); ok("click the biggest app", apps == ["\(Suit.memory.name) " + (deck.vitals.biggest.first?.name ?? "?")])
        inside(PaneMap.source); ok("the arrow goes to the source", went == [.memory])
        tile(.cpu); await wait(0.5); inside(PaneMap.row(.cpu, 0)); ok("click a busy app", apps.count == 2)
        tile(.network); await wait(0.5); inside(PaneMap.button); ok("speed button", speeds == 1)
        tile(.access); await wait(0.5); inside(PaneMap.button); ok("capsule switch", quiets == 1)
        let l = Posts.shown(deck.access), c = Posts.center(1, l.count, in: PaneMap.posts); click(PaneMap.pad + c.x, PaneMap.top(p.rows) + c.y); ok("click an app with access", met == [l[1].id])
        tile(.storage); await wait(0.5); click(180, PaneMap.top(p.rows) + 200); ok("storage goes to its settings", went.last == .storage)
        key(53, "\u{1b}"); ok("escape folds", p.focus == nil && deck.isOpen); key(20, "3"); ok("key 3 opens Memory", p.focus == .memory); key(36, "\r"); ok("return goes to the source", went.last == .memory)
        key(48, "\t"); ok("tab moves on", p.focus == .cpu); key(5, "g"); ok("typing searches", deck.tray.query == "g" && p.focus == nil); key(53, "\u{1b}"); ok("escape clears", deck.tray.query.isEmpty && deck.isOpen)
        key(124, ""); ok("arrow enters the icons", deck.tray.focus != nil); key(36, "\r"); ok("return opens an icon", picked.count == 2)
        for i in 0..<14 { p.focus = [nil, .cpu, .access, .memory][i % 4]; await wait(0.03) }; await wait(1.3); ok("fast switching settles", p.tiles.allSatisfy { $0.frame == PaneMap.place($0.suit, focus: p.focus, rows: p.rows).0 })
        mouse(.leftMouseDown, CGPoint(x: 8, y: deck.top + 300)); ok("click beside it closes", !deck.isOpen); await wait(0.8); ok("window is gone", !panel.isVisible)
        print(bad == 0 ? "ALL PANE MOVES PASSED" : "\(bad) FAILED")
    }
    /// An app that gains access while alerts are hidden keeps its alert until someone clicks. Quitting, starting and reading change nothing.
    static func alertsTest(_ access: Access) async {
        var bad = 0
        func ok(_ n: String, _ c: Bool) { if !c { bad += 1 }; print(c ? "pass" : "FAIL", n) }
        defer { for k in ["known", "quiet", "hushed"] { UserDefaults.standard.removeObject(forKey: k) }; UserDefaults.standard.removePersistentDomain(forName: Pill.domain) }
        let fixture = UserDefaults(suiteName: Pill.domain)!; fixture.set(["theirs"], forKey: Pill.key); fixture.synchronize()
        let old = Access.Client(id: "x.old", name: "Old", path: nil), new = Access.Client(id: "x.new", name: "New", path: nil)
        func set() -> Set<String> { Set(Pill.saved() ?? []) }
        access.pretend([old, new], known: ["x.old", "x.gone"], quiet: true)
        for _ in 0..<2 { access.resume(); await wait(0.6); access.read(); await wait(0.4); _ = access.standDown() }
        access.resume(); await wait(0.6); access.pretend([old, new], known: access.known, quiet: access.quiet)
        ok("a new app is not hidden by itself", access.known == ["x.old", "x.gone"] && set() == ["theirs", "x.old", "x.gone"] && access.fresh.map(\.id) == ["x.new"])
        access.trust(new, true); await wait(0.8)
        ok("a click hides it", access.known.contains("x.new") && set().contains("x.new"))
        access.trust(new, false); await wait(0.8)
        ok("a click brings it back", !access.known.contains("x.new") && !set().contains("x.new"))
        access.setQuiet(false) { _ in }; await wait(0.8)
        ok("switching off gives every alert back", set() == ["theirs"])
        access.setQuiet(true) { _ in }; await wait(0.8)
        ok("switching on again takes the apps there are now", access.known == ["x.old", "x.new"])
        _ = access.standDown()
        print(bad == 0 ? "ALERTS PASSED" : "\(bad) FAILED")
    }
    /// With the opening animation off, both styles are in place on their first frame and gone right after closing.
    static func stillTest(_ cloche: Cloche, _ x: CGFloat, _ screen: NSScreen) async {
        var bad = 0
        func ok(_ n: String, _ c: Bool) { if !c { bad += 1 }; print(c ? "pass" : "FAIL", n) }
        defer { UserDefaults.standard.removeObject(forKey: Deck.livelyKey) }
        for style in Style.allCases {
            for lively in [false, true] {
                UserDefaults.standard.set(lively, forKey: Deck.livelyKey); cloche.demoStyle(style)
                let panel = cloche.demo(at: x, screen: screen), d = panel.deck
                let there = style == .pane ? d.pane.sheet == d.pane.full && d.pane.content == 1 && d.pane.tiles.allSatisfy { $0.wind == 1 }
                    : d.appear == 1 && d[d.front].pos == d.rest && d[d.front].scale == 1 && d[d.front].reveal == 1
                let icons = !d.tray.beads.isEmpty && d.tray.beads.allSatisfy { $0.pos == $0.target && $0.scale == 1 }
                ok("\(style.rawValue) \(lively ? "still animates by default" : "opens at once")", lively ? !there && !icons : there && icons)
                if !lively {
                    await wait(0.3)
                    ok("\(style.rawValue) stays put", style == .pane ? d.pane.sheet == d.pane.full : abs(d[d.front].pos.x - d.rest.x) + abs(d[d.front].pos.y - d.rest.y) < 0.5 && d[d.front].reveal == 1)
                    d.show(.memory); d.pane.focus = .memory; await wait(0.05)
                    ok("\(style.rawValue) still moves when used", style == .pane ? d.pane[.memory].frame != PaneMap.place(.memory, focus: .memory, rows: d.pane.rows).0 : d[.icons].pos != d.rest)
                    d.pane.focus = nil
                }
                panel.dismiss(); await wait(0.12)
                ok("\(style.rawValue) \(lively ? "animates closing" : "is gone at once")", panel.isVisible == lively)
                await wait(0.8)
            }
        }
        print(bad == 0 ? "STILL PASSED" : "\(bad) FAILED")
    }
    /// Every icon Cloche hides can be brought back on its own, also while its app is closed.
    static func settingsTest(_ cloche: Cloche) {
        let domain = SwitchList.domain; var bad = 0
        func ok(_ n: String, _ c: Bool) { if !c { bad += 1 }; print(c ? "pass" : "FAIL", n) }
        func b(_ s: String) -> [String: Any] { ["bundle": ["_0": s]] }
        func seed(_ list: [Any]?) {
            let d = list.map { try! PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
            CFPreferencesSetValue("trackedApplications" as CFString, d as CFData?, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            precondition(CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        }
        func entry(_ id: String, _ on: Bool, _ covers: [String]) -> [Any] { [b(id), ["isAllowed": on, "menuItemLocations": covers.map(b)] as [String: Any]] }
        func on(_ id: String) -> Bool? { cloche.switches.read()?.entries.first { $0.owner == id }?.allowed }
        let calc = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        Installed.find = { ["x.closed", "x.family", "x.off"].contains($0) ? calc : nil }
        seed(entry("x.closed", true, ["x.closed"]) + entry("x.family", true, ["x.helper"]) + entry("x.off", false, ["x.off"]) + entry("x.deleted", true, ["x.deleted"]))
        defer { seed(nil); for k in ["kept", "ledger", "switchAdditions"] { UserDefaults.standard.removeObject(forKey: k) } }
        cloche.demoTook([])
        ok("a closed app is hidden", on("x.closed") == false)
        ok("and is in the list", cloche.apps.contains { $0.id == "x.closed" && $0.name == "Calculator" && !$0.open })
        ok("one the user turned off is not ours to list", !cloche.apps.contains { $0.id == "x.off" } && on("x.off") == false)
        ok("a deleted app is not listed", !cloche.apps.contains { $0.id == "x.deleted" })
        cloche.keep("x.closed", true); cloche.demoTook([])
        ok("turning it off brings only that icon back", on("x.closed") == true && on("x.family") == false)
        ok("it stays in the list", cloche.apps.contains { $0.id == "x.closed" } && cloche.isKept("x.closed"))
        cloche.keep("x.closed", false); cloche.demoTook([])
        ok("and can be hidden again", on("x.closed") == false && !cloche.isKept("x.closed"))
        cloche.demoTook(["x.closed"]); cloche.keep("x.closed", true); cloche.demoTook(["x.closed"])
        ok("an open app stays in the list when it is given back", cloche.apps.contains { $0.id == "x.closed" && $0.open })
        cloche.keep("x.closed", false); cloche.demoTook(["z.last"])
        ok("icons there are now come first", cloche.apps.first?.id == "z.last" && cloche.apps.count > 1)
        cloche.keep("x.family", true); cloche.demoTook(["x.helper"])
        ok("an app and its helper share one line", cloche.apps.filter { ["x.family", "x.helper"].contains($0.id) }.map(\.id) == ["x.helper"] && cloche.isKept("x.helper"))
        cloche.keep("x.helper", false); cloche.demoTook(["x.helper"])
        ok("and one switch", !cloche.isKept("x.helper") && !cloche.isKept("x.family") && on("x.family") == false)
        print(bad == 0 ? "SETTINGS PASSED" : "\(bad) FAILED")
    }
    static func cleanupTest(_ cloche: Cloche) {
        let switches = cloche.switches, domain = SwitchList.domain
        func seed(_ data: Data?) {
            CFPreferencesSetValue("trackedApplications" as CFString, data as CFData?, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            precondition(CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
        }
        func encoded(_ list: [Any]) -> Data {
            try! PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
        }
        let id = ["bundle": ["_0": "a.app"]], helper = ["bundle": ["_0": "a.helper"]]
        let initial = encoded([id, ["isAllowed": true, "menuItemLocations": [helper], "other": 7] as [String: Any]])
        seed(initial)
        Installed.find = { $0 == "a.app" ? URL(fileURLWithPath: "/") : nil }
        defer { seed(nil); UserDefaults.standard.removePersistentDomain(forName: Pill.domain) }

        // Removal must fail even when the icons are back if the hidden list is unreadable.
        let fixture = UserDefaults(suiteName: Pill.domain)!
        func alerts(_ value: Any) { fixture.set(value, forKey: Pill.key); precondition(fixture.synchronize()) }
        alerts(["existing"])
        precondition(Pill.hush(["new"]))
        alerts("unreadable")
        precondition(switches.adoptPill() && switches.apply(hidden: ["a.app", Pill.agent]))
        precondition(switches.mend("a.app"))
        precondition(!cloche.restoreSettings() && switches.read()!.matches(initial))
        alerts(["existing", "new"])
        precondition(cloche.restoreSettings() && Pill.saved() == ["existing"])

        // A restart before the first visibility change still owes a structural cleanup.
        precondition(switches.adoptPill())
        precondition(SwitchList().restoreAll() && switches.read()!.matches(initial))

        // Preserve later edits, and keep our records across an unreadable switch list.
        precondition(switches.apply(hidden: ["a.app"]) && switches.mend("a.app"))
        let other = ["bundle": ["_0": "later.helper"]]
        precondition(Pill.hush(["new"]))
        seed(Data([0]))
        precondition(!cloche.restoreSettings() && Pill.saved() == ["existing"])
        seed(encoded([id, ["isAllowed": false, "menuItemLocations": [helper, id, other], "other": 8] as [String: Any]]))
        precondition(cloche.restoreSettings())
        let expected = encoded([id, ["isAllowed": true, "menuItemLocations": [helper, other], "other": 8] as [String: Any]])
        precondition(switches.read()!.matches(expected))

        // macOS can drop and recreate an entry, even between two reads. Its own location must stay.
        for sawDrop in [false, true] {
            seed(initial)
            precondition(switches.apply(hidden: ["a.app"]) && switches.mend("a.app"))
            seed(encoded([]))
            if sawDrop {
                precondition(!cloche.restoreSettings() && switches.ledger.contains("a.app"))
            }
            // Even an identical list belongs to macOS after an observed disappearance.
            let locations = sawDrop ? [helper, id] : [id]
            seed(encoded([id, ["isAllowed": false, "menuItemLocations": locations] as [String: Any]]))
            let visible = encoded([id, ["isAllowed": true, "menuItemLocations": locations] as [String: Any]])
            precondition(SwitchList().restoreAll() && switches.read()!.matches(visible))
        }

        // If macOS extended our new switch, retain its metadata and restore visibility.
        seed(initial)
        precondition(switches.adoptPill() && switches.apply(hidden: [Pill.agent]))
        let agent = ["bundle": ["_0": Pill.agent]]
        let changed = encoded([agent, ["isAllowed": false, "location": agent, "menuItemLocations": [agent], "other": 1] as [String: Any]])
        seed(changed)
        precondition(cloche.restoreSettings())
        precondition(switches.read()!.matches(SwitchDocument(changed)!.setting([Pill.agent: true])!))

        // Simulate a quit interrupted after removing the switch but before clearing the ledgers.
        seed(initial)
        precondition(switches.adoptPill() && switches.apply(hidden: [Pill.agent]))
        seed(initial)
        precondition(SwitchList().restoreAll() && switches.read()!.matches(initial))

        let existing = SwitchDocument(initial)!.adding(Pill.agent)!
        seed(existing)
        precondition(!switches.adoptPill() && switches.apply(hidden: [Pill.agent]))
        seed(initial)
        precondition(!cloche.restoreSettings() && switches.ledger.contains(Pill.agent))
        seed(SwitchDocument(existing)!.setting([Pill.agent: false])!)
        precondition(cloche.restoreSettings() && switches.read()!.matches(existing))
        precondition(cloche.restoreSettings())

        // An app deleted while hidden takes its switch with it. Nothing is owed for it, so removing Cloche must still work.
        seed(initial)
        precondition(switches.apply(hidden: ["a.app"]))
        seed(encoded([]))
        precondition(!cloche.restoreSettings())
        Installed.find = { _ in nil }
        precondition(cloche.restoreSettings())
        print("CLEANUP PASSED")
    }

    static func selfTest() {
        func b(_ s: String) -> [String: Any] { ["bundle": ["_0": s]] }
        let list: [Any] = [b("a.app"), ["isAllowed": true, "menuItemLocations": [b("a.app"), b("a.helper")], "x": 7],
                           ["path": "/bin/x"], ["odd": 1], b("b.app"), ["isAllowed": false]]
        let d = SwitchDocument(try! PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0))!
        precondition(d.owner(of: "a.helper") == "a.app" && d.owner(of: "zzz") == nil && d.entries.count == 2)
        let raw = try! PropertyListSerialization.propertyList(from: d.setting(["a.app": false])!, format: nil) as! [Any]
        precondition((raw[1] as! [String: Any])["isAllowed"] as! Bool == false && (raw[1] as! [String: Any])["x"] as! Int == 7)
        precondition((raw[3] as! [String: Any])["odd"] as! Int == 1 && raw.count == 6)
        precondition(SwitchDocument(Data([1, 2])) == nil)
        let more = SwitchDocument(d.adding("new.app")!)!
        precondition(more.entries.count == 3 && more.entries.last!.allowed && more.adding("new.app") == nil && d.adding("a.app") == nil)
        print("switch list self-test passed")
        // The hidden list, on a made-up settings file: what others put there stays, what Cloche adds goes again.
        func tool(_ a: [String]) { let p = Process(); p.launchPath = "/usr/bin/defaults"; p.arguments = a; try! p.run(); p.waitUntilExit() }
        tool(["write", Pill.domain, Pill.key, "-array", "user.hid", "both"])
        precondition(Pill.saved() == ["user.hid", "both"])
        precondition(Pill.hush(["both", "one", "two"]) && Set(Pill.saved()!) == ["user.hid", "both", "one", "two"])
        precondition(Pill.restore(["one"]) && Set(Pill.saved()!) == ["user.hid", "both", "two"])
        precondition(Pill.restore() && Pill.saved()! == ["user.hid", "both"] && Pill.restore())
        tool(["delete", Pill.domain])
        let c = Pill.parse(["clients": [["client": ["identityKey": "bundle:a.b", "displayName": "A"], "addedTime": 5.0, "taps": [["lastAssertedTime": 90.0]]]],
                            "usage": [["source": ["identityKey": "path:/usr/bin/x"], "target": ["identityKey": "bundle:c", "displayName": "C"], "usage": ["lastUsageTime": 40.0]],
                                      ["source": ["identityKey": "path:/usr/bin/x"], "target": ["identityKey": "*allApps"], "usage": ["lastUsageTime": 60.0]], ["junk": 1]]], now: 100)
        precondition(c.count == 2 && c[0].listens && c[0].last == 10 && c[1].name == "x" && c[1].reached == ["C"] && c[1].last == 40)
        print("capsule list self-test passed")
    }
}
private struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.86, green: 0.80, blue: 0.70), Color(red: 0.36, green: 0.52, blue: 0.55), Color(red: 0.12, green: 0.24, blue: 0.28)], startPoint: .topTrailing, endPoint: .bottomLeading)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(0..<14) { i in Text("The quick brown fox jumps over the lazy dog while the morning grass is still wet with cloche. Line \(i), and then some more words to bend.").font(.system(size: 15)).lineLimit(1).fixedSize() }
            }.foregroundStyle(.white.opacity(0.85)).padding(20).frame(maxWidth: .infinity, alignment: .topTrailing)
        }
    }
}
#endif
