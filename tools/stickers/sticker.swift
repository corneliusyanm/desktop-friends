// Turns raw frames into sticker frames: fits the dog, adds bounce and the white outline. The feeling comes from the
// dog itself: no text, no symbols, only a tiny heart, tears and a sleep bubble.
//   sticker <raw folder> <out folder> <name>     (writes 512 x 512 PNG frames and ms.txt, the time per frame)
import AppKit

let args = CommandLine.arguments
let raw = URL(filePath: args[1]).appending(path: args[3]), out = URL(filePath: args[2]).appending(path: args[3]), name = args[3]
let S: CGFloat = 512, tau = CGFloat.pi * 2
func image(_ i: Int) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(raw.appending(path: String(format: "f%05d.png", i)) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(s, 0, nil)
}
var frames: [CGImage] = []
while let f = image(frames.count) { frames.append(f) }
var points: [[String: CGPoint]] = frames.map { _ in [:] }
for line in try! String(contentsOf: raw.appending(path: "points.txt"), encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: " "); if let i = Int(p[0]), i < points.count { points[i][String(p[1])] = CGPoint(x: Double(p[2])!, y: Double(p[3])!) }
}

/// Where the dog is in the raw frames, over the whole loop.
func bounds(_ f: CGImage) -> CGRect {
    let w = f.width, h = f.height; var a = [UInt8](repeating: 0, count: w * h)
    let c = CGContext(data: &a, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
    c.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h)); var x0 = w, x1 = 0, y0 = h, y1 = 0
    for y in 0..<h { for x in 0..<w where a[y * w + x] > 40 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
}
let box = stride(from: 0, to: frames.count, by: 3).map { bounds(frames[$0]) }.reduce(CGRect.null) { $0.union($1) }

/// Per sticker: the room the dog gets (from the top left; close-ups run past the bottom edge), the frame that tells the
/// story, and the bounce around the feet: squash, lean, lift and growing toward you.
struct Look { var area: CGRect; var first = 0; var squash: (CGFloat) -> CGFloat = { _ in 0 }; var lean: (CGFloat) -> CGFloat = { _ in 0 }; var lift: (CGFloat) -> CGFloat = { _ in 0 }; var near: (CGFloat) -> CGFloat = { _ in 0 } }
func beat(_ n: CGFloat, _ f: CGFloat = 0) -> (CGFloat) -> CGFloat { { sin(tau * ($0 * n - f)) } }
func bump(_ u: CGFloat, _ at: CGFloat, _ width: CGFloat) -> CGFloat { exp(-pow((u - at) / width, 2)) }
func closeUp(_ height: CGFloat, top: CGFloat = 26) -> CGRect { .init(x: 6, y: top, width: 500, height: height) }
let full = CGRect(x: 14, y: 16, width: 484, height: 482)
let looks: [String: Look] = [
    "hi": .init(area: closeUp(700, top: 40), first: 30, squash: { u in 0.05 * bump(u, 0.24, 0.035) - 0.05 * bump(u, 0.17, 0.04) + 0.012 * beat(8)(u) }, lift: { u in -410 * (1 - smooth((u - 0.06) / 0.13) * (1 - smooth((u - 0.86) / 0.11))) }),
    "love": .init(area: closeUp(640, top: 40), first: 12, squash: { 0.025 * beat(2)($0) }),
    "laugh": .init(area: full, first: 4, squash: { 0.035 * beat(4)($0) }),
    "wiggle": .init(area: full, first: 4, squash: { 0.03 * beat(4, 0.1)($0) }, lean: { 0.05 * beat(2)($0) }),
    "cry": .init(area: closeUp(740, top: 34), first: 6),
    "angry": .init(area: closeUp(560), first: 4, squash: { u in 0.09 * bump(u, 0.70, 0.05) - 0.05 * bump(u, 0.52, 0.06) }),
    "shock": .init(area: closeUp(600, top: 56), first: 26, squash: { u in 0.10 * bump(u, 0.07, 0.035) - 0.07 * bump(u, 0.15, 0.04) + 0.08 * bump(u, 0.30, 0.035) }),
    "judge": .init(area: closeUp(740), first: 44),
    "sulk": .init(area: full, first: 36, squash: { u in -0.03 * bump(u, 0.69, 0.05) + 0.03 * bump(u, 0.78, 0.05) }),
    "please": .init(area: closeUp(620), first: 10, squash: { 0.012 * beat(4)($0) }),
    "what": .init(area: closeUp(650), first: 16, squash: { u in 0.03 * bump(u, 0.10, 0.03) + 0.03 * bump(u, 0.60, 0.03) }),
    "lick": .init(area: closeUp(610, top: 60), first: 8, near: { u in 0.12 * (0.5 - 0.5 * cos(tau * u * 2)) }),
    "ok": .init(area: closeUp(690), first: 16),
    "blep": .init(area: closeUp(740), first: 10, squash: { 0.008 * beat(1)($0) }),
    "faint": .init(area: full, first: 40, squash: { u in 0.06 * bump(u, 0.29, 0.025) }),
    "lazy": .init(area: full, first: 36, squash: { 0.012 * beat(1, 0.3)($0) }),
    "sleep": .init(area: .init(x: 10, y: 16, width: 456, height: 470), first: 30, squash: { 0.022 * beat(1, 0.25)($0) }),
    "omw": .init(area: .init(x: 22, y: 30, width: 462, height: 452), first: 4, lean: { _ in 0.05 }, lift: { 10 * abs(beat(1)($0)) - 5 }),
    "dance": .init(area: full, first: 6, squash: { 0.05 * beat(4)($0) }, lean: { 0.06 * beat(2)($0) }),
]
let look = looks[name]!
let fit = min(look.area.width / box.width, look.area.height / box.height)
let tall = box.height * fit, foot = CGPoint(x: look.area.midX, y: tall < look.area.height - 40 ? look.area.midY + tall / 2 : look.area.minY + tall)            // middle of the dog's bottom edge

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
func canvas(_ draw: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high; c.translateBy(x: 0, y: S); c.scaleBy(x: 1, y: -1); draw(c); return c.makeImage()!      // y goes down
}
func put(_ img: CGImage, _ r: CGRect, _ c: CGContext) { c.saveGState(); c.translateBy(x: 0, y: r.minY + r.maxY); c.scaleBy(x: 1, y: -1); c.draw(img, in: r); c.restoreGState() }
func smooth(_ x: CGFloat) -> CGFloat { let t = min(max(x, 0), 1); return t * t * (3 - 2 * t) }
// MARK: Props
func at(_ c: CGContext, _ p: CGPoint, _ size: CGFloat, _ turn: CGFloat = 0, _ draw: () -> Void) {
    guard size > 0.10 else { return }; c.saveGState(); c.translateBy(x: p.x, y: p.y); c.rotate(by: turn); c.scaleBy(x: size, y: size); draw(); c.restoreGState()
}
func heart(_ c: CGContext, _ p: CGPoint, _ size: CGFloat, _ turn: CGFloat = 0, _ hex: UInt32 = 0xF2547D) {
    at(c, p, size, turn) {
        let h = CGMutablePath(); h.move(to: .init(x: 0, y: 26)); h.addCurve(to: .init(x: 0, y: -12), control1: .init(x: -44, y: -2), control2: .init(x: -22, y: -40)); h.addCurve(to: .init(x: 0, y: 26), control1: .init(x: 22, y: -40), control2: .init(x: 44, y: -2))
        c.addPath(h); c.setFillColor(color(hex)); c.fillPath(); c.setFillColor(color(0xFFFFFF, 0.55)); c.fillEllipse(in: .init(x: -18, y: -17, width: 10, height: 8))
    }
}
func drop(_ c: CGContext, _ p: CGPoint, _ size: CGFloat, _ turn: CGFloat = 0) {
    at(c, p, size, turn) {
        let d = CGMutablePath(); d.move(to: .init(x: 0, y: -20)); d.addCurve(to: .init(x: 0, y: 14), control1: .init(x: -5, y: -8), control2: .init(x: -22, y: 14)); d.addCurve(to: .init(x: 0, y: -20), control1: .init(x: 22, y: 14), control2: .init(x: 5, y: -8))
        c.addPath(d); c.setFillColor(color(0x6CC4F5)); c.fillPath(); c.setFillColor(color(0xFFFFFF, 0.7)); c.fillEllipse(in: .init(x: -7, y: 0, width: 5, height: 7))
    }
}
let n = frames.count, step = n > 84 ? 3 : 2, count = n / step      // slow, long ones get 10 frames per second instead of 15, to stay small
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for k in 0..<count {
    let i = (look.first / step + k) % count * step, u = CGFloat(i) / CGFloat(n), sq = look.squash(u), lean = look.lean(u), near = 1 + look.near(u)
    // Raw pixels to the sticker: fit, then bounce around the feet.
    let T = CGAffineTransform(translationX: -box.midX, y: -box.maxY).concatenating(.init(scaleX: fit * near * (1 + sq), y: fit * near * (1 - sq))).concatenating(.init(a: 1, b: 0, c: -lean, d: 1, tx: 0, ty: 0)).concatenating(.init(translationX: foot.x, y: foot.y - look.lift(u) + tall * (near - 1) * 0.55))
    let P = points[i].mapValues { $0.applying(T) }, eyeL = P["LidTop.R"]!, eyeR = P["LidTop.L"]!      // left and right as we see them
    let (a, b) = eyeL.x < eyeR.x ? (eyeL, eyeR) : (eyeR, eyeL), d = max(hypot(b.x - a.x, b.y - a.y), 30), ex = CGPoint(x: (b.x - a.x) / d, y: (b.y - a.y) / d)
    func face(_ x: CGFloat, _ y: CGFloat) -> CGPoint { let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2); return .init(x: m.x + (ex.x * x - ex.y * y) * d, y: m.y + (ex.y * x + ex.x * y) * d) }      // in eye distances: right, down
    let art = canvas { c in
        c.saveGState(); c.concatenate(T); put(frames[i], .init(x: 0, y: 0, width: frames[i].width, height: frames[i].height), c); c.restoreGState()
        switch name {
        case "love":                                                    // one tiny heart
            let v = (u + 0.72).truncatingRemainder(dividingBy: 1); heart(c, .init(x: 452 + 7 * sin(v * 8), y: 150 - 78 * v), 0.80 * smooth(v * 5) * smooth((1 - v) * 4), 0.15)
        case "cry":                                                     // tears well up and roll down
            for (s, f) in [(-1.0, 0.0), (1.0, 0.42)] as [(CGFloat, CGFloat)] {
                let v = (u + f).truncatingRemainder(dividingBy: 1), roll = max(0, (v - 0.35) / 0.65), p = face(s * (0.50 + 0.10 * sin(roll * 2.2)), 0.17 + 1.05 * roll * roll); drop(c, p, d / 150 * smooth(v * 3.2) * smooth((1 - v) * 7), -s * 0.10)
            }
        case "sleep":                                                   // a small bubble that breathes along
            let q = P["Tongue2"]!, r = 7 + 13 * (0.5 - 0.5 * cos(tau * u)); at(c, .init(x: q.x + 50 + r * 0.9, y: q.y - 30 - r * 0.3), 1) { c.setFillColor(color(0xC9EAFB, 0.75)); c.fillEllipse(in: .init(x: -r, y: -r, width: 2 * r, height: 2 * r)); c.setStrokeColor(color(0x8CCBEA)); c.setLineWidth(2); c.strokeEllipse(in: .init(x: -r, y: -r, width: 2 * r, height: 2 * r)); c.setFillColor(color(0xFFFFFF, 0.9)); c.fillEllipse(in: .init(x: -r * 0.5, y: -r * 0.55, width: r * 0.35, height: r * 0.35)) }
        default: break
        }
    }
    // The white outline WhatsApp recommends, so it reads on any background.
    let white = canvas { c in put(art, .init(x: 0, y: 0, width: S, height: S), c); c.setBlendMode(.sourceIn); c.setFillColor(color(0xFFFFFF)); c.fill(.init(x: 0, y: 0, width: S, height: S)) }
    let done = canvas { c in for r in [3.5, 7.0] as [CGFloat] { for j in 0..<24 { let g = tau * CGFloat(j) / 24; put(white, .init(x: r * cos(g), y: r * sin(g), width: S, height: S), c) } }; put(art, .init(x: 0, y: 0, width: S, height: S), c) }
    let dest = CGImageDestinationCreateWithURL(out.appending(path: String(format: "%03d.png", k)) as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(dest, done, nil); CGImageDestinationFinalize(dest)
}
try! String(step == 3 ? 100 : 67).write(to: out.appending(path: "ms.txt"), atomically: true, encoding: .utf8)
print(name, count, "frames, dog \(Int(box.width * fit)) x \(Int(box.height * fit))")
