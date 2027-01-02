import SwiftUI

/// Where each display's scale lies, on the card and on the glass. The window and the drawing share these places.
enum Dials {
    static func band(_ i: Int, _ n: Int) -> CGRect { let top: CGFloat = n < 2 ? 166 : 178, h = (n < 2 ? 108 : 104) / CGFloat(max(1, n)); return CGRect(x: 26, y: top + CGFloat(i) * h, width: 236, height: h) }
    static func at(_ p: CGPoint, _ n: Int) -> Int? { (0..<n).first { band($0, n).insetBy(dx: -12, dy: 0).contains(p) } }
}

/// The scale being held. Pulled past its end it gives a little, and springs back when let go.
@Observable @MainActor
final class Dimmer {
    var held: CGDirectDisplayID?
    private(set) var pull: CGFloat = 0
    private(set) var swell: CGFloat = 0
    @ObservationIgnored private var goal: CGFloat = 0
    @ObservationIgnored private var vel: CGFloat = 0

    /// `x` along a scale of this width. Returns the light it asks for.
    func move(_ x: CGFloat, of width: CGFloat) -> Double {
        let past = x < 0 ? x : max(0, x - width)
        goal = past / (1 + abs(past) / 10)
        return Double(min(1, max(0, x / width)))
    }
    func letGo() { held = nil; goal = 0 }
    func step(_ dt: CGFloat, calm: Bool) {
        let size: CGFloat = held == nil ? 0 : 1
        if calm { if pull != 0 { pull = 0 }; if swell != size { swell = size }; return }
        var left = dt, p = pull
        while left > 0 { let h = min(left, 1 / 240); left -= h; vel += ((goal - p) * 420 - vel * (held == nil ? 17 : 34)) * h; p += vel * h }
        if abs(p - goal) < 0.02, abs(vel) < 0.3 { p = goal; vel = 0 }
        if p != pull { pull = p }
        let s = swell + (size - swell) * (1 - exp(-dt * 16))
        if swell != size { swell = abs(s - size) < 0.004 ? size : s }
    }
}

/// More light, taller rays. The last lit one is orange: that is the one to take hold of.
struct Rays: View {
    let level: Double, reveal: CGFloat, count: Int
    var pointer: CGFloat?, pull: CGFloat = 0, swell: CGFloat = 0
    var ink = Color.white, faint = 0.24, low: CGFloat = 0.2, middle = false
    private static let room: CGFloat = 14       // on either side, for a scale pulled past its end
    var body: some View {
        Canvas { ctx, full in
            var ctx = ctx; ctx.translateBy(x: Self.room, y: 0)
            let s = CGSize(width: full.width - Self.room * 2, height: full.height), p = s.width / CGFloat(count), lit = max(1, Int((level * Double(count)).rounded())), shown = CGFloat(lit) * min(1, max(0, reveal))
            for i in 0..<count {
                let k = (CGFloat(i) + 0.5) / CGFloat(count), on = CGFloat(i) < shown, last = on && i == Int(shown.rounded(.up)) - 1
                // Pulled past the end, the rays there spread like a stretched band.
                let x = k * s.width + pull * (pull > 0 ? k * k : (1 - k) * (1 - k))
                let near = pointer.map { exp(-pow((x - $0) / 15, 2)) } ?? 0
                var h = s.height * (low + (0.84 - low) * pow(k, 1.7)) * (1 + 0.1 * swell) * pop(reveal * 1.5 - k * 0.5) + s.height * 0.13 * near
                if last { h = max(h + s.height * 0.12, s.height * 0.5) }
                let w = p * (last ? 0.72 : 0.46 + 0.1 * near)
                h = min(s.height, max(w, h))
                ctx.fill(Path(roundedRect: CGRect(x: x - w / 2, y: middle ? (s.height - h) / 2 : s.height - h, width: w, height: h), cornerRadius: w / 2), with: .color(last ? Tone.ember : on ? ink : ink.opacity(faint)))
            }
        }
        .padding(.horizontal, -Self.room)
    }
}

enum Light {
    static func word(_ v: Double) -> String { v >= 0.6 ? L("Bright") : v >= 0.3 ? L("Soft") : v >= 0.05 ? L("Dim") : L("Dark") }
    static func off(_ n: Int) -> String { n > 1 ? L("Turn off my screens") : L("Turn off my screen") }
}

/// Is it too bright, or should it be off?
struct DisplayFace: View {
    let card: Card, screens: Screens, dimmer: Dimmer
    var body: some View {
        let list = screens.list, n = list.count
        let over = card.pointer.flatMap { Dials.at($0, n) }, press = dimmer.held == nil && card.pointer.map(Rows.speed.contains) ?? false
        let s = list.first { $0.id == dimmer.held } ?? over.map { list[$0] } ?? list.first
        ZStack(alignment: .topLeading) {
            Head(suit: .display)
            if let s, let v = s.level { Answer(word: Light.word(v), note: n == 1 ? L("%d%% on %@", Int((v * 100 * min(1, card.reveal)).rounded()), s.name) : dimmer.held == nil && over == nil ? L("%d displays", n) : s.name) }
            else { Answer(word: L("Fixed"), note: L("This display sets its own light")) }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, d in
                let b = Dials.band(i, n), mine = dimmer.held == d.id, h: CGFloat = n == 1 ? 88 : n == 2 ? 24 : 13
                if n > 1 {
                    HStack { Text(d.name).lineLimit(1); Spacer(); Text("\(Int(((d.level ?? 0) * 100).rounded()))%").monospacedDigit() }
                        .font(.system(size: 12.5, weight: .medium)).frame(width: b.width, height: 16).position(x: b.midX, y: b.minY + 8).opacity(card.reveal)
                }
                Rays(level: d.level ?? 0, reveal: card.reveal, count: 48, pointer: over == i || mine ? card.pointer.map { $0.x - b.minX } : nil,
                     pull: mine || (dimmer.held == nil && n == 1) ? dimmer.pull : 0, swell: mine ? dimmer.swell : 0, ink: Tone.ink, faint: 0.17)
                    .frame(width: b.width, height: h).position(x: b.midX, y: n == 1 ? b.midY : b.minY + 17 + h / 2)
            }
            HStack(spacing: 7) {
                Image(systemName: "moon.fill").font(.system(size: 13, weight: .semibold))
                Text(Light.off(NSScreen.screens.count)).font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundStyle(Tone.fill(.display))
            .frame(width: Rows.speed.width, height: Rows.speed.height)
            .background(Capsule().fill(Tone.ink.opacity(press ? 0.8 : 1)))
            .scaleEffect(press ? 1.03 : 1).animation(.spring(duration: 0.25, bounce: 0.4), value: press)
            .position(x: Rows.speed.midX, y: Rows.speed.midY)
        }
    }
}

/// The same on the glass: one line for each display, always within reach.
struct DisplayStrip: View {
    let deck: Deck, reveal: CGFloat
    var body: some View {
        let list = deck.screens.list, n = list.count, q = deck.pane.pointer, rows = deck.pane.rows, d = deck.dimmer
        ZStack(alignment: .topLeading) {
            Color.clear
            if n == 0 { Label(Light.off(NSScreen.screens.count), systemImage: "moon.fill").font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 14).frame(maxHeight: .infinity) }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                let r = PaneMap.line(i, rows), home = PaneMap.strip(rows), x = r.minX - home.minX, y = r.midY - home.minY, mine = d.held == s.id
                let over = mine || (d.held == nil && q.map { PaneMap.grip(i, rows).contains($0) } ?? false)
                Image(systemName: n == 1 ? "sun.max.fill" : s.builtIn ? "laptopcomputer" : "display").font(.system(size: n == 1 ? 13.5 : 12, weight: .medium)).position(x: 21, y: y)
                Rays(level: s.level ?? 0, reveal: reveal, count: 42, pointer: over ? q.map { $0.x - r.minX } : nil, pull: mine || (d.held == nil && n == 1) ? d.pull : 0, swell: mine ? d.swell : 0, low: 0.3, middle: true)
                    .frame(width: r.width, height: r.height).position(x: x + r.width / 2, y: y)
                Text("\(Int(((s.level ?? 0) * 100 * min(1, reveal)).rounded()))%").font(.system(size: 12.5, weight: .medium)).monospacedDigit().frame(width: 40, alignment: .trailing).position(x: home.width - 33, y: y)
            }
        }
    }
}
