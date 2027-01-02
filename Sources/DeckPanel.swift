import SwiftUI

/// A clear window under the menu bar that the deck lives in. It takes the keyboard while open without activating Cloche.
@MainActor
final class DeckPanel: NSPanel {
    let deck: Deck
    private let surface = DeckSurface()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var outside: Any?
    private(set) var closedAt = Date.distantPast
    var onPick: ((Bead, Bool) -> Void)?
    var onGo: ((Suit) -> Void)?
    var onApp: ((Vitals.Hog, Suit, (NSView, CGPoint)) -> Void)?
    var onSpeed: (() -> Void)?
    var onClient: ((Access.Client, (NSView, CGPoint)) -> Void)?
    var onQuiet: (() -> Void)?
    var onSettings: (() -> Void)?
    var onOff: (() -> Void)?
    var onRelease: ((Bead) -> Void)?
    var onReorder: (() -> Void)?
    var onClosed: (() -> Void)?
    var busy = false        // a menu is open under an icon
    var patient = Date.distantPast      // until then, losing the keyboard doesn't close the deck
    #if DEMO
    static var pace = 1.0
    static var stubborn = false
    /// "--behind": the test stays behind every other window and leaves the keyboard alone.
    static let behind = CommandLine.arguments.contains("--behind")
    static let low = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    #else
    static let pace = 1.0
    static let stubborn = false
    #endif

    init(vitals: Vitals, access: Access, screens: Screens) {
        deck = Deck(vitals: vitals, access: access, screens: screens)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .statusBar; isFloatingPanel = true; hidesOnDeactivate = false; becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: DeckView(deck: deck).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        host.safeAreaRegions = []
        surface.panel = self
        surface.addSubview(host); host.autoresizingMask = [.width, .height]
        contentView = surface
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ f: NSRect, to s: NSScreen?) -> NSRect { f }

    /// `anchor` is the icon's centre in screen coordinates.
    func open(from anchor: CGPoint, on screen: NSScreen, showing suit: Suit = .icons) {
        deck.pane.screens = deck.screens.list.count
        let bar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let width = min(screen.frame.width, 1344), height = bar + (deck.style == .pane ? PaneMap.height(4) + 70 : Deck.drop + Deck.size.height + 116)
        let x = min(max(anchor.x - width / 2, screen.frame.minX), screen.frame.maxX - width)
        setFrame(NSRect(x: x, y: screen.frame.maxY - height, width: width, height: height), display: false)
        surface.subviews.first?.frame = surface.bounds
        deck.origin = CGPoint(x: anchor.x - x, y: bar / 2)
        deck.top = bar; deck.width = width
        deck.center = min(max(anchor.x - x, Deck.size.width / 2 + 24), width - Deck.size.width / 2 - 112)
        deck.handCenter = width / 2
        deck.open(on: suit)
        #if DEMO
        if Self.behind { level = NSWindow.Level(Self.low.rawValue + 1); ignoresMouseEvents = true; orderFrontRegardless() } else { makeKeyAndOrderFront(nil) }
        #else
        makeKeyAndOrderFront(nil)
        #endif
        run()
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { if self?.busy == false, !Self.stubborn { self?.why("outside click"); self?.dismiss() } }
        }
    }

    func dismiss() {
        guard deck.isOpen else { return }
        deck.close(); closedAt = Date(); downAt = nil
        if let outside { NSEvent.removeMonitor(outside) }; outside = nil
        run()
    }

    override func resignKey() { super.resignKey(); if !busy, Date() > patient, !Self.stubborn { why("lost keyboard to \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")"); dismiss() } }
    private func why(_ s: String) {
        #if DEMO || VERIFY
        if deck.isOpen { FileHandle.standardError.write("closing: \(s)\n".data(using: .utf8)!) }
        #endif
    }

    private func run() {
        #if DEMO
        if Self.dark || Self.behind {
            guard hand == nil else { return }
            var last = CACurrentMediaTime()
            let t = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { let now = CACurrentMediaTime(); self?.advance(now - last); last = now } }
            RunLoop.main.add(t, forMode: .common); hand = t; return
        }
        #endif
        guard link == nil else { return }
        lastTick = 0
        let l = surface.displayLink(target: self, selector: #selector(frame(_:)))
        l.add(to: .main, forMode: .common); link = l
    }
    #if DEMO
    /// With the display off macOS sends no frames, so the tests bring their own clock.
    static var dark = false
    private var hand: Timer?
    #endif
    @objc private func frame(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 1 / 120 : l.timestamp - lastTick
        lastTick = l.timestamp
        advance(dt)
    }
    private func advance(_ dt: Double) {
        deck.step(dt * Self.pace)
        if deck.gathered {
            link?.invalidate(); link = nil
            #if DEMO
            hand?.invalidate(); hand = nil
            #endif
            orderOut(nil); onClosed?()
        }
    }

    // MARK: Keyboard

    private var tray: Tray { deck.tray }
    override func keyDown(with e: NSEvent) {
        if deck.style == .pane { return paneKey(e) }
        let onIcons = !deck.isSpread && deck.front == .icons
        switch e.keyCode {
        case 53:
            if !tray.query.isEmpty { tray.query = ""; tray.refocus() } else if deck.isSpread { deck.spread(false) } else { dismiss() }
        case 48: deck.flip(forward: !e.modifierFlags.contains(.shift), side: e.modifierFlags.contains(.shift) ? 1 : -1)
        case 123, 124:
            let on = e.keyCode == 124
            deck.cursor = nil
            if deck.isSpread { deck.spread(false) }
            else if onIcons, tray.focus != nil { _ = tray.move(on ? 1 : -1) }
            else { deck.flip(forward: on, side: on ? -1 : 1) }
        case 125: deck.cursor = nil; if onIcons { _ = tray.move(tray.focus == nil ? 1 : tray.columns) } else if !deck.isSpread { deck.spread(true) }
        case 126: deck.cursor = nil; if deck.isSpread { deck.spread(false) } else if onIcons, tray.focus != nil, !tray.move(-tray.columns) { tray.setFocus(nil) }
        case 36, 76:
            if deck.isSpread { deck.spread(false) }
            else if !onIcons { onGo?(deck.front) }
            else if let b = tray.beads.first(where: { $0.id == tray.focus && tray.matches($0) }) ?? (tray.query.isEmpty ? nil : tray.shown.first) { onPick?(b, false) }
        case 51: if !tray.query.isEmpty { tray.query.removeLast(); tray.refocus() }
        case 49 where tray.query.isEmpty: deck.spread(!deck.isSpread)
        default:
            guard e.modifierFlags.intersection([.command, .control]).isEmpty, let t = e.characters, !t.isEmpty,
                  t.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) else { return }
            if tray.query.isEmpty, let n = Int(t), let s = Suit(rawValue: n - 1) { return deck.show(s) }
            // Typing always means looking for an icon.
            if !onIcons { deck.show(.icons) }
            deck.cursor = nil; tray.query += t; tray.refocus()
        }
    }

    // MARK: Mouse

    fileprivate var downAt: CGPoint?
    private var downCard: Card?
    private var lastDrag: (p: CGPoint, t: TimeInterval, v: CGVector)?

    fileprivate func down(_ p: CGPoint) {
        downAt = p; downCard = nil; lastDrag = nil
        if deck.style == .pane { return paneDown(p) }
        if let i = deck.tab(at: p) { downAt = nil; return i == Suit.count ? deck.spread(!deck.isSpread) : deck.show(Suit(rawValue: i)!) }
        guard let c = deck.hit(p) else { return dismiss() }
        if c.suit == .display, deck.isSpread || c.suit == deck.front, take(Dials.at(deck.local(p, c), deck.screens.list.count)) { return slide(p) }
        downCard = c; deck.pressed = c.suit
        if c.suit == .icons, c.suit == deck.front, !deck.isSpread, let i = tray.bead(at: deck.local(p, c)) { tray.pressed = tray.beads[i].id; tray.setFocus(i); deck.pressed = nil }
    }
    fileprivate func drag(_ p: CGPoint, _ t: TimeInterval) {
        if deck.dimmer.held != nil { return slide(p) }
        if deck.style == .pane { return paneDrag(p) }
        guard let downAt, let c = downCard else { return }
        let dx = p.x - downAt.x, dy = p.y - downAt.y
        if tray.held == nil, deck.grab == nil, hypot(dx, dy) > 6 {
            if let id = tray.pressed { tray.held = id; tray.pressed = nil; tray.setFocus(nil) }
            else if !deck.isSpread, c.suit == deck.front { deck.pressed = nil; deck.grab = (.zero, deck.local(downAt, c).y < Deck.size.height * 0.62 ? 1 : -1) }
        }
        if tray.held != nil { tray.drag(to: deck.local(p, deck[.icons]), overBar: p.y < deck.top + 4) }
        if deck.grab != nil {
            deck.grab?.offset = CGVector(dx: dx, dy: dy)
            let gap = lastDrag.map { max(0.004, t - $0.t) } ?? 1
            let v = lastDrag.map { CGVector(dx: (p.x - $0.p.x) / gap * 0.6 + $0.v.dx * 0.4, dy: (p.y - $0.p.y) / gap * 0.6 + $0.v.dy * 0.4) } ?? .zero
            lastDrag = (p, t, v)
        }
    }
    fileprivate func up(_ p: CGPoint, _ t: TimeInterval) {
        if deck.dimmer.held != nil { deck.dimmer.letGo(); downAt = nil; aimed = nil; return }
        if deck.style == .pane { return paneUp(p) }
        defer { downAt = nil; downCard = nil; tray.pressed = nil; tray.held = nil; tray.overBar = false; deck.pressed = nil }
        if let id = tray.held, let b = tray.beads.first(where: { $0.id == id }) {
            if tray.overBar { onRelease?(b) } else { onReorder?() }
        } else if deck.grab != nil {
            let stale = lastDrag.map { t - $0.t > 0.08 } ?? true
            release(stale ? .zero : lastDrag?.v ?? .zero)
        } else if let id = tray.pressed {
            if let i = tray.bead(at: deck.local(p, deck[.icons])), tray.beads[i].id == id { onPick?(tray.beads[i], false) }
        } else if let c = downCard, deck.hit(p) === c { click(c, deck.local(p, c)) }
    }
    /// A press on a display's scale takes hold of it; from then on the pointer is the light.
    private func take(_ i: Int?) -> Bool { guard let i else { return false }; deck.dimmer.held = deck.screens.list[i].id; return true }
    private func slide(_ p: CGPoint) {
        guard let id = deck.dimmer.held, let i = deck.screens.list.firstIndex(where: { $0.id == id }) else { return }
        let r = deck.style == .pane ? PaneMap.line(i, pane.rows) : Dials.band(i, deck.screens.list.count), x = deck.style == .pane ? pane.local(p).x : deck.local(p, deck[.display]).x
        deck.screens.set(id, deck.dimmer.move(x - r.minX, of: r.width))
    }
    private func click(_ c: Card, _ p: CGPoint) {
        if !deck.isSpread, c.suit != deck.front { return deck.show(c.suit) }        // an edge peeking out of the stack
        if c.suit == .network, Rows.speed.contains(p) { onSpeed?(); return }
        if c.suit == .display, Rows.speed.contains(p) { onOff?(); return }
        if c.suit == .access {
            if Rows.speed.contains(p) { onQuiet?(); return }
            let list = Posts.shown(deck.access)
            if let i = Posts.at(p, list.count) {
                let q = Posts.center(i, list.count)
                onClient?(list[i], (surface, deck.global(CGPoint(x: q.x - 14, y: q.y + 26), c))); return
            }
        }
        let list = Rows.list(c.suit, deck.vitals)
        if let i = Rows.at(p, c.suit), list.indices.contains(i) {
            let b = Rows.rect(c.suit, i)
            onApp?(list[i], c.suit, (surface, deck.global(CGPoint(x: b.minX + 10, y: b.maxY + 4), c))); return
        }
        guard c.suit == .icons else { onGo?(c.suit); return }
        if p.x > Deck.size.width - 66, p.y < 62 { onSettings?() } else if deck.isSpread { deck.show(.icons) }
    }
    private func release(_ v: CGVector) {
        switch deck.letGo(velocity: v) {
        case .dismiss: dismiss()
        case .flipped, .spread: NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        case .back: break
        }
    }
    fileprivate func right(_ p: CGPoint) {
        if deck.style == .pane {
            guard pane.full.contains(p) else { return dismiss() }
            if let i = tray.bead(at: pane.local(p)) { onPick?(tray.beads[i], true) }
            return
        }
        guard let c = deck.hit(p) else { return dismiss() }
        if c.suit == .icons, c.suit == deck.front, !deck.isSpread, let i = tray.bead(at: deck.local(p, c)) { onPick?(tray.beads[i], true) }
    }

    // MARK: Trackpad and wheel

    private var swipe = CGVector.zero, swipeSpeed = CGVector.zero, lastWheel = 0.0
    fileprivate func scroll(_ e: NSEvent) {
        guard !busy, tray.held == nil, downAt == nil, e.momentumPhase == [] else { return }
        if deck.style == .pane { return paneScroll(e) }
        if e.phase == [] {                                                          // a mouse wheel: one notch, one card
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            guard abs(d) > 0.5 else { return }
            defer { lastWheel = e.timestamp }
            guard e.timestamp - lastWheel > 0.18, !deck.isSpread else { return }
            return deck.flip(forward: d < 0, side: d < 0 ? -1 : 1)
        }
        if e.phase.contains(.began) { swipe = .zero; swipeSpeed = .zero }
        swipe.dx += e.scrollingDeltaX; swipe.dy += e.scrollingDeltaY
        swipeSpeed = CGVector(dx: swipeSpeed.dx * 0.5 + e.scrollingDeltaX * 30, dy: swipeSpeed.dy * 0.5 + e.scrollingDeltaY * 30)
        let done = e.phase.contains(.ended) || e.phase.contains(.cancelled)
        if deck.isSpread { if done, swipe.dy < -40 { deck.spread(false) }; return }
        if deck.grab == nil, hypot(swipe.dx, swipe.dy) > 4, !done { deck.grab = (.zero, 1) }
        deck.grab?.offset = swipe
        if done, deck.grab != nil { release(swipeSpeed) }
    }
    private var pinch: CGFloat = 0
    fileprivate func magnify(_ e: NSEvent) {
        if deck.style == .pane { return }
        if e.phase == .began { pinch = 0 }
        pinch += e.magnification
        if pinch > 0.14, !deck.isSpread { deck.spread(true); pinch = 0 }
        if pinch < -0.14, deck.isSpread { deck.spread(false); pinch = 0 }
    }

    // MARK: The pane

    private var pane: Pane { deck.pane }
    private var aimed: CGPoint?         // where the press started, on the sheet

    private func focus(_ s: Suit?) {
        let to = s == .icons || s == .display ? nil : s
        guard pane.focus != to else { return }
        pane.focus = to; deck.onFlip?()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    private func paneDown(_ p: CGPoint) {
        guard pane.full.contains(p) else { downAt = nil; return dismiss() }
        let q = pane.local(p); aimed = q
        if take(deck.screens.list.indices.first { PaneMap.grip($0, pane.rows).contains(q) }) { return slide(p) }
        if let i = tray.bead(at: q) { tray.pressed = tray.beads[i].id; tray.setFocus(i) }
    }
    private func paneDrag(_ p: CGPoint) {
        guard let downAt else { return }
        if tray.held == nil, let id = tray.pressed, hypot(p.x - downAt.x, p.y - downAt.y) > 6 { tray.held = id; tray.pressed = nil; tray.setFocus(nil) }
        if tray.held != nil { tray.drag(to: pane.local(p), overBar: p.y < deck.top + 4) }
    }
    private func paneUp(_ p: CGPoint) {
        defer { downAt = nil; aimed = nil; tray.pressed = nil; tray.held = nil; tray.overBar = false }
        guard downAt != nil else { return }
        let q = pane.local(p)
        if let id = tray.held, let b = tray.beads.first(where: { $0.id == id }) { if tray.overBar { onRelease?(b) } else { onReorder?() }; return }
        if let id = tray.pressed { if let i = tray.bead(at: q), tray.beads[i].id == id { onPick?(tray.beads[i], false) }; return }
        guard let a = aimed else { return }
        let gear = PaneMap.settings(pane.rows)
        if gear.contains(q), gear.contains(a) { onSettings?(); return }
        let off = PaneMap.off(pane.rows)
        if off.contains(q), off.contains(a) { onOff?(); return }
        guard let s = pane.suit(at: q), s == pane.suit(at: a), s != .icons, s != .display else { return }
        guard s == pane.focus else { return focus(s) }
        let i = pane.inside(q)
        func hang(_ x: CGFloat, _ y: CGFloat) -> (NSView, CGPoint) { (surface, CGPoint(x: p.x - i.x + x, y: p.y - i.y + y)) }
        if PaneMap.back.insetBy(dx: -4, dy: -4).contains(i) { return focus(nil) }
        if PaneMap.source.contains(i) || s == .storage { onGo?(s); return }
        if s == .network, PaneMap.button.contains(i) { onSpeed?(); return }
        if s == .access {
            if PaneMap.button.contains(i) { onQuiet?(); return }
            let list = Posts.shown(deck.access)
            if let n = Posts.at(i, list.count, in: PaneMap.posts) { let c = Posts.center(n, list.count, in: PaneMap.posts); onClient?(list[n], hang(c.x - 14, c.y + 28)) }
            return
        }
        let list = Rows.list(s, deck.vitals)
        if let n = PaneMap.row(at: i, s), list.indices.contains(n) { let r = PaneMap.row(s, n); onApp?(list[n], s, hang(r.minX + 10, r.maxY + 3)) }
    }
    private func paneKey(_ e: NSEvent) {
        deck.cursor = nil
        if pane.pointer != nil { pane.pointer = nil }
        switch e.keyCode {
        case 53: if !tray.query.isEmpty { tray.query = ""; tray.refocus() } else if pane.focus != nil { focus(nil) } else { dismiss() }
        case 48: pane.cycle(e.modifierFlags.contains(.shift) ? -1 : 1)
        case 123, 124: let by = e.keyCode == 124 ? 1 : -1; if pane.focus != nil { pane.cycle(by) } else { _ = tray.move(by) }
        case 125: if pane.focus == nil, !tray.move(tray.focus == nil ? 1 : tray.columns) { focus(.memory) }
        case 126: if pane.focus != nil { focus(nil) } else if tray.focus != nil, !tray.move(-tray.columns) { tray.setFocus(nil) }
        case 36, 76:
            if let s = pane.focus { onGo?(s) }
            else if let b = tray.beads.first(where: { $0.id == tray.focus && tray.matches($0) }) ?? (tray.query.isEmpty ? nil : tray.shown.first) { onPick?(b, false) }
        case 51: if !tray.query.isEmpty { tray.query.removeLast(); tray.refocus() }
        default:
            guard e.modifierFlags.intersection([.command, .control]).isEmpty, let t = e.characters, !t.isEmpty,
                  t.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }) else { return }
            if tray.query.isEmpty, let n = Int(t), let s = Suit(rawValue: n - 1) { return focus(s) }
            if tray.query.isEmpty, t == " " { return focus(nil) }
            focus(nil); tray.query += t; tray.refocus()
        }
    }
    private func paneScroll(_ e: NSEvent) {
        if e.phase.contains(.began) { swipe = .zero }
        swipe.dx += e.scrollingDeltaX; swipe.dy += e.scrollingDeltaY
        if e.phase.contains(.ended), abs(swipe.dx) > 46, abs(swipe.dx) > abs(swipe.dy) { pane.cycle(swipe.dx < 0 ? 1 : -1) }
    }

    /// Where a menu should hang from, in the surface's coordinates.
    func menuPoint(for id: String) -> (NSView, CGPoint) {
        if deck.style == .pane { let b = tray.beads.first { $0.id == id }?.target ?? CGPoint(x: 40, y: 40); return (surface, CGPoint(x: pane.home.x + b.x - 20, y: pane.home.y + b.y + 24)) }
        let c = deck[.icons], b = tray.beads.first { $0.id == id }?.target ?? CGPoint(x: 144, y: 178)
        return (surface, CGPoint(x: c.pos.x - Deck.size.width / 2 + b.x - 24, y: c.pos.y - Deck.size.height / 2 + b.y + tray.side / 2 + 9))
    }
}

/// Owns every mouse event so the physics, not SwiftUI, decides what is under the pointer.
private final class DeckSurface: NSView {
    weak var panel: DeckPanel?
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { bounds.contains(convert(p, from: superview)) ? self : nil }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    private func at(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func mouseMoved(with e: NSEvent) { if panel?.busy == false { panel?.deck.hover(at(e)) } }
    override func mouseExited(with e: NSEvent) { if panel?.busy == false { panel?.deck.hover(nil) } }
    override func mouseDown(with e: NSEvent) { panel?.down(at(e)) }
    override func mouseDragged(with e: NSEvent) { panel?.deck.cursor = at(e); panel?.drag(at(e), e.timestamp) }
    override func mouseUp(with e: NSEvent) { panel?.up(at(e), e.timestamp) }
    override func rightMouseDown(with e: NSEvent) { panel?.right(at(e)) }
    override func scrollWheel(with e: NSEvent) { panel?.scroll(e) }
    override func magnify(with e: NSEvent) { panel?.magnify(e) }
}
