import AppKit

/// The one icon left in the menu bar: a glass dome on its plate. What is under it rises with the number of icons kept there,
/// and the dome lifts off the plate for a moment when they come out or go back in.
@MainActor
final class BarIcon {
    let item: NSStatusItem
    private var level: CGFloat = 0, levelVel: CGFloat = 0
    private var squash: CGFloat = 0, squashVel: CGFloat = 0
    private var goal: CGFloat = 0.5
    private var phase: CGFloat = 0
    private var timer: Timer?

    init() {
        // First run only: take the place just left of macOS's own icons.
        let key = "NSStatusItem Preferred Position Cloche"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(300.0, forKey: key) }
        item = NSStatusBar.system.statusItem(withLength: 24)
        item.autosaveName = "Cloche"
        item.button?.setAccessibilityLabel("Cloche")
        item.button?.toolTip = "Cloche"
        draw()
    }

    func set(level: CGFloat, gulp: CGFloat = 0) {
        goal = level; squashVel += gulp
        guard timer == nil else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { self.level = level; squashVel = 0; return draw() }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func tick() {
        for _ in 0..<4 {
            let h: CGFloat = 1 / 120
            levelVel += ((goal - level) * 150 - levelVel * 15) * h; level += levelVel * h
            squashVel += (-squash * 260 - squashVel * 12) * h; squash += squashVel * h
        }
        phase += 0.42
        if abs(goal - level) < 0.004, abs(levelVel) < 0.02, abs(squash) < 0.01, abs(squashVel) < 0.05 {
            timer?.invalidate(); timer = nil; level = goal; squash = 0
        }
        draw()
    }

    private func draw() {
        let level = min(1, max(0, level)), squash = max(-0.25, min(0.25, squash)), phase = phase
        let wave = min(1, abs(levelVel) * 0.8) * 1.3
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.translateBy(x: 9, y: 9); c.setStrokeColor(.black); c.setFillColor(.black); c.setLineCap(.round); c.setLineJoin(.round)
            c.setLineWidth(1.4); c.move(to: CGPoint(x: -7.2, y: -7.2)); c.addLine(to: CGPoint(x: 7.2, y: -7.2)); c.strokePath()
            c.translateBy(x: 0, y: min(1.9, abs(squash) * 9))
            func dome(_ r: CGFloat, _ floor: CGFloat) {
                c.move(to: CGPoint(x: -r, y: floor)); c.addLine(to: CGPoint(x: -r, y: -0.9))
                c.addArc(center: CGPoint(x: 0, y: -0.9), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
                c.addLine(to: CGPoint(x: r, y: floor)); c.closePath()
            }
            c.setLineWidth(1.3); dome(5.6, -4.9); c.strokePath()
            c.fillEllipse(in: CGRect(x: -1.05, y: 5.0, width: 2.1, height: 2.1))
            c.saveGState(); dome(3.9, -3.3); c.clip()
            let y = -3.3 + level * 6.3
            c.move(to: CGPoint(x: -8, y: -8))
            for x in stride(from: CGFloat(-8), through: 8, by: 0.5) { c.addLine(to: CGPoint(x: x, y: y + sin(x * 0.9 + phase) * wave)) }
            c.addLine(to: CGPoint(x: 8, y: -8)); c.closePath(); c.fillPath()
            c.restoreGState()
            return true
        }
        image.isTemplate = true
        item.button?.image = image
    }
}
