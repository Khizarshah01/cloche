import AppKit
// Draws Cloche's app icon: a glass dome over a handful of apps at first light.
let N = 1024.0
func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
func grad(_ c: [CGColor], _ l: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: c as CFArray, locations: l)! }
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
func scene(_ c: CGContext) {
    c.drawLinearGradient(grad([rgb(0.05, 0.16, 0.14), rgb(0.16, 0.36, 0.30), rgb(0.48, 0.63, 0.58), rgb(0.95, 0.84, 0.66)], [0, 0.36, 0.7, 1]),
        start: CGPoint(x: 250, y: 100), end: CGPoint(x: 780, y: 930), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.drawRadialGradient(grad([rgb(1, 0.93, 0.76, 0.85), rgb(1, 0.9, 0.7, 0)], [0, 1]), startCenter: CGPoint(x: 800, y: 850), startRadius: 0, endCenter: CGPoint(x: 800, y: 850), endRadius: 430, options: [])
}
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35)); c.addPath(tile); c.setFillColor(rgb(0.1, 0.2, 0.2)); c.fillPath(); c.restoreGState()
c.saveGState(); c.addPath(tile); c.clip(); scene(c)
let R = 236.0, mid = 512.0, spring = 486.0, floor = 300.0
func dome(_ k: Double = 0) -> CGPath {
    let p = CGMutablePath(), r = R - k
    p.move(to: CGPoint(x: mid - r, y: floor + k)); p.addLine(to: CGPoint(x: mid - r, y: spring))
    p.addArc(center: CGPoint(x: mid, y: spring), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
    p.addLine(to: CGPoint(x: mid + r, y: floor + k)); p.closeSubpath(); return p
}
func round(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
// the plate
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: rgb(0, 0.05, 0.05, 0.55)); c.addPath(round(214, 252, 596, 46, 23)); c.setFillColor(rgb(0.93, 0.95, 0.93)); c.fillPath(); c.restoreGState()
c.saveGState(); c.addPath(round(214, 252, 596, 46, 23)); c.clip()
c.drawLinearGradient(grad([rgb(0.66, 0.74, 0.71), rgb(0.98, 0.99, 0.97)], [0, 1]), start: CGPoint(x: 0, y: 252), end: CGPoint(x: 0, y: 298), options: []); c.restoreGState()
// the back of the glass
c.saveGState(); c.addPath(dome()); c.clip()
c.drawLinearGradient(grad([rgb(1, 1, 1, 0.10), rgb(1, 1, 1, 0.26)], [0, 1]), start: CGPoint(x: mid, y: floor), end: CGPoint(x: mid, y: spring + R), options: [])
// what it keeps
func app(_ x: Double, _ y: Double, _ col: CGColor) {
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -7), blur: 16, color: rgb(0, 0.05, 0.05, 0.45)); c.addPath(round(x, y, 112, 112, 30)); c.setFillColor(col); c.fillPath(); c.restoreGState()
}
app(mid - 184, 302, rgb(0.69, 0.79, 0.98)); app(mid - 56, 302, rgb(0.93, 0.38, 0.21)); app(mid + 72, 302, rgb(0.07, 0.07, 0.08))
app(mid - 120, 426, rgb(0.99, 0.99, 0.98)); app(mid + 8, 426, rgb(0.88, 0.96, 0.40)); app(mid - 56, 550, rgb(0.96, 0.71, 0.82))
// the front of the glass
let sheen = grad([rgb(1, 1, 1, 0), rgb(1, 1, 1, 0), rgb(1, 1, 1, 0.34)], [0, 0.72, 1])
c.saveGState(); c.clip(to: CGRect(x: 0, y: spring, width: N, height: N))
c.drawRadialGradient(sheen, startCenter: CGPoint(x: mid, y: spring), startRadius: 0, endCenter: CGPoint(x: mid, y: spring), endRadius: R, options: []); c.restoreGState()
c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: N, height: spring))
for side in [-1.0, 1] { c.drawLinearGradient(sheen, start: CGPoint(x: mid, y: 0), end: CGPoint(x: mid + side * R, y: 0), options: []) }
c.restoreGState()
c.restoreGState()
c.addPath(dome(4)); c.setStrokeColor(rgb(1, 1, 1, 0.82)); c.setLineWidth(8); c.strokePath()
c.saveGState(); c.setLineCap(.round); c.setLineWidth(20); c.setStrokeColor(rgb(1, 1, 1, 0.92))
c.addArc(center: CGPoint(x: mid, y: spring), radius: R - 40, startAngle: .pi * 0.64, endAngle: .pi * 0.86, clockwise: false); c.strokePath(); c.restoreGState()
// the knob
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: rgb(0, 0.05, 0.05, 0.4)); c.setFillColor(rgb(0.98, 0.99, 0.97)); c.fillEllipse(in: CGRect(x: mid - 33, y: spring + R - 4, width: 66, height: 66)); c.restoreGState()
c.restoreGState()
c.addPath(tile); c.setStrokeColor(rgb(1, 1, 1, 0.16)); c.setLineWidth(3); c.strokePath()
let out = CommandLine.arguments[1]
let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: out))
