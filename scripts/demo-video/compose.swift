// AgentFlow demo video compositor.
//
// Inputs (made by scripts/demo-video/make-demo.sh):
//   <capture>/watch/*.png + frames.txt  timestamped captures of the Connect IQ simulator
//                                       running the watch app's demo tour (Tour.mc)
//   <capture>/monkeydo.log              "TOUR n" markers with timestamps
//   <capture>/phone/*.png               iPhone simulator screenshots (DemoMode.swift scenes)
// Output: raw BGRA frames on stdout (piped into ffmpeg) and a WAV soundtrack.
//
// Usage: compose <capture> <bezel.png> <audio.wav> [stills dir t1,t2,...]
import AppKit
import CoreGraphics
import Foundation
import ImageIO

let W = 1920, H = 1080, FPS = 30.0
let args = CommandLine.arguments
let capDir = args[1], bezelPath = args[2], audioPath = args[3]
let stillsDir: String? = args.count > 5 ? args[4] : nil
let stillTimes: [Double] = args.count > 5 ? args[5].split(separator: ",").map { Double($0)! } : []

// MARK: - Inputs

func loadImage(_ path: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}

var marks = [Int: Double]()
for line in try! String(contentsOfFile: capDir + "/monkeydo.log", encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: " ")
    if p.count >= 3, p[1] == "TOUR", let i = Int(p[2]) { marks[i] = Double(p[0])! }
}
let T0 = marks[0]!
func M(_ i: Int) -> Double { marks[i]! - T0 }

let frames: [(Int, Double)] = try! String(contentsOfFile: capDir + "/frames.txt", encoding: .utf8)
    .split(separator: "\n").map { let p = $0.split(separator: " "); return (Int(p[0])!, Double(p[1])!) }

// The device image has an opaque white surround: flood-fill it from the edges to
// transparent, and fade the anti-aliased rim by its whiteness so no halo shows.
func cutOutBezel(_ img: CGImage) -> CGImage {
    let w = img.width, h = img.height
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let px = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    func white(_ i: Int) -> Bool { px[i * 4] > 225 && px[i * 4 + 1] > 225 && px[i * 4 + 2] > 225 }
    var bg = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    for x in 0..<w { stack.append(x); stack.append((h - 1) * w + x) }
    for y in 0..<h { stack.append(y * w); stack.append(y * w + w - 1) }
    // plus the white pockets where the straps meet the case (corners only, so the
    // white START and GARMIN lettering on the bezel stays)
    for i in 0..<(w * h) where white(i) {
        let x = i % w, y = i / w
        if (y < 235 || y > 650) && (x < 230 || x > 400) { stack.append(i) }
    }
    while let i = stack.popLast() {
        if bg[i] || !white(i) { continue }
        bg[i] = true
        let x = i % w, y = i / w
        if x > 0 { stack.append(i - 1) }; if x < w - 1 { stack.append(i + 1) }
        if y > 0 { stack.append(i - w) }; if y < h - 1 { stack.append(i + w) }
    }
    for i in 0..<(w * h) {
        if bg[i] { for k in 0..<4 { px[i * 4 + k] = 0 }; continue }
        let x = i % w, y = i / w
        var near = false
        for dy in -2...2 { for dx in -2...2 {
            let xx = x + dx, yy = y + dy
            if xx >= 0, xx < w, yy >= 0, yy < h, bg[yy * w + xx] { near = true }
        } }
        if near {   // rim pixel = watch colour blended with white: recover alpha
            let m = Double(max(px[i * 4], px[i * 4 + 1], px[i * 4 + 2]))
            let a = min(1, max(0, (255 - m) / (255 - 70)))
            for k in 0..<3 { px[i * 4 + k] = UInt8(min(Double(px[i * 4 + k]), 70) * a) }
            px[i * 4 + 3] = UInt8(a * 255)
        }
    }
    return c.makeImage()!
}
// Display location in the device image (simulator.json) and in a 2x window capture.
let dispInBezel = CGRect(x: 114, y: 231, width: 416, height: 416)
let dispInCapture = CGRect(x: 228, y: 518, width: 832, height: 832)
let bezel = cutOutBezel(loadImage(bezelPath))

var phone = [String: CGImage]()
for n in ["base", "saved", "ask", "waiting", "online", "search"] { phone[n] = loadImage("\(capDir)/phone/\(n).png") }

var watchCache: (Int, CGImage)? = nil
func watchScreen(tour t: Double) -> CGImage {
    let abs = T0 + t
    var lo = 0, hi = frames.count - 1
    while lo < hi { let mid = (lo + hi + 1) / 2; if frames[mid].1 <= abs { lo = mid } else { hi = mid - 1 } }
    let idx = frames[lo].0
    if let c = watchCache, c.0 == idx { return c.1 }
    let img = loadImage(String(format: "%@/watch/%05d.png", capDir, idx)).cropping(to: dispInCapture)!
    watchCache = (idx, img)
    return img
}

// MARK: - Timeline

let INTRO = 5.0, TS = 1.0
let tourEnd = M(23)
func V(_ t: Double) -> Double { INTRO + t - TS }
let FIND = V(tourEnd), PRIV = FIND + 7.5, OUTRO = PRIV + 8.5, TOTAL = OUTRO + 6.5

func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(max(x, a), b) }
func ease(_ x: Double) -> Double { let c = clamp(x); return c * c * (3 - 2 * c) }
func ramp(_ v: Double, _ a: Double, _ b: Double) -> Double { ease((v - a) / (b - a)) }
func win(_ v: Double, _ a: Double, _ b: Double, _ fi: Double = 0.35, _ fo: Double = 0.3) -> Double {
    ramp(v, a, a + fi) * (1 - ramp(v, b - fo, b))
}

enum Btn { case start, up, down }
// Button centres in the device image (simulator.json).
func btnPos(_ b: Btn) -> CGPoint {
    switch b { case .start: return CGPoint(x: 571, y: 308); case .up: return CGPoint(x: 37, y: 437); case .down: return CGPoint(x: 73, y: 578) }
}
let pressesTour: [(Double, Btn)] = [
    (M(1), .start), (M(3), .start), (M(5), .start),
    (M(6), .start), (M(8), .start), (M(10), .up), (M(11), .down), (M(12), .start), (M(14), .start), (M(15), .start),
    (M(17), .start), (M(19), .start),
]
let presses: [(Double, Btn)] = pressesTour.map { (V($0.0), $0.1) }

// Haptic patterns from Haptics.mc: [on, off, on, ...] in ms.
let LISTENING = [100.0], READY = [90.0, 150, 90], SAVED = [100.0], APPROVAL = [120.0, 150, 120, 150, 120], DONE = [450.0]
let buzzesTour: [(Double, [Double])] = [
    (M(2), LISTENING), (M(4), READY), (M(5), SAVED),
    (M(7), LISTENING), (M(9), READY), (M(12) + 5.0, APPROVAL), (M(15) + 3.0, DONE),
    (M(18), LISTENING), (M(20), SAVED),
]
let buzzes: [(Double, [Double])] = buzzesTour.map { (V($0.0), $0.1) }
func buzzOn(_ v: Double) -> Bool {
    for (s, p) in buzzes where v >= s && v < s + 1.2 {
        var t = s
        for (i, ms) in p.enumerated() { let e = t + ms / 1000; if i % 2 == 0, v >= t, v < e { return true }; t = e }
    }
    return false
}

enum Beam { case w2p, p2w, p2c, c2p, fail }
func uplink(_ t: Double, _ next: Double) -> [(Double, Beam)] {   // stop → transcribe → text on the watch
    [(t, .w2p), (t + 0.45, .p2c), (t + 0.9, .c2p), (next - 0.45, .p2w)]
}
let beamsA: [(Double, Beam)] = [(M(1), .w2p), (M(2) - 0.5, .p2w)]
let beamsB: [(Double, Beam)] = [(M(5), .w2p), (M(6), .w2p), (M(7) - 0.5, .p2w)]
let beamsC: [(Double, Beam)] = [
    (M(12), .w2p), (M(17), .w2p), (M(18) - 0.5, .p2w),
    (M(19), .w2p), (M(19) + 0.45, .fail), (M(20) - 0.45, .p2w),
    (M(22) - 1.5, .p2c), (M(22) - 1.0, .c2p), (M(22) - 0.45, .p2w),
]
let beamsTour: [(Double, Beam)] = beamsA + uplink(M(3), M(4)) + beamsB + uplink(M(8), M(9)) + beamsC
let beams: [(Double, Beam)] = beamsTour.map { (V($0.0), $0.1) }
let BEAM_DUR = 0.45

let phoneStates: [(Double, String)] = [
    (-1, "base"), (V(M(5)) + 0.45, "saved"), (V(M(12)) + 0.5, "ask"),
    (V(M(20)), "waiting"), (V(M(22)) - 0.9, "online"), (FIND + 2.6, "search"),
]
// Rows to highlight when they appear (screenshot pixels).
let row1 = CGRect(x: 49, y: 1074, width: 1108, height: 266)
let highlights: [(Double, [CGRect], UInt32)] = [
    (V(M(5)) + 0.45, [row1], 0x6EE7A8),
    (V(M(12)) + 0.5, [row1], 0x9D8CFF),
    (V(M(20)), [CGRect(x: 49, y: 508, width: 1108, height: 256), CGRect(x: 49, y: 1393, width: 1108, height: 197)], 0xFFB347),
    (V(M(22)) - 0.9, [row1], 0x6EE7A8),
]

struct Chapter { let a: Double, b: Double, kicker: String }
let chapters = [
    Chapter(a: INTRO - 0.7, b: V(M(6)) - 0.3, kicker: "01  ·  CAPTURE"),
    Chapter(a: V(M(6)) - 0.3, b: V(M(16)), kicker: "02  ·  ASK  ·  PREVIEW"),
    Chapter(a: V(M(16)), b: FIND, kicker: "03  ·  NO SIGNAL"),
    Chapter(a: FIND, b: PRIV, kicker: "04  ·  YOUR LIBRARY"),
    Chapter(a: PRIV, b: OUTRO, kicker: "05  ·  PRIVACY"),
]
struct Caption { let a: Double, b: Double, title: String, sub: String }
let captions = [
    Caption(a: INTRO - 0.7, b: V(M(1)), title: "Thoughts on the move.", sub: "Mid-run, mid-commute, hands full. Your Garmin is the button."),
    Caption(a: V(M(1)), b: V(M(3)), title: "Press START and speak.", sub: "Your iPhone's mic does the listening, even locked in your pocket."),
    Caption(a: V(M(3)), b: V(M(4)), title: "Press START to stop.", sub: "Speech becomes text in about a second."),
    Caption(a: V(M(4)), b: V(M(5)), title: "Back on your wrist.", sub: "Save it, ask an agent, or redo it."),
    Caption(a: V(M(5)), b: V(M(6)) - 0.3, title: "Saved to Thoughts.", sub: "Every capture lands on your phone, ready when you are."),
    Caption(a: V(M(6)) - 0.3, b: V(M(10)), title: "Hand it to an agent.", sub: "Same press. Same speech. A different destination."),
    Caption(a: V(M(10)), b: V(M(12)), title: "Press UP to ask.", sub: "Claude for answers. Claude Code for work on your computer."),
    Caption(a: V(M(12)), b: V(M(12) + 5), title: "It gets to work.", sub: "Progress shows on your wrist while you keep moving."),
    Caption(a: V(M(12) + 5), b: V(M(15)), title: "Risky step? You decide.", sub: "Allow takes two presses, so it never happens by accident."),
    Caption(a: V(M(15)), b: V(M(15) + 3), title: "Approved. Back to work.", sub: "Only the step you allowed goes ahead."),
    Caption(a: V(M(15) + 3), b: V(M(16)), title: "Done. Feel it, move on.", sub: "The full answer waits on your phone."),
    Caption(a: V(M(16)), b: V(M(20)), title: "Out of signal? Keep talking.", sub: "Trails, tunnels, basements."),
    Caption(a: V(M(20)), b: V(M(22)) - 1.6, title: "Saved for later.", sub: "The recording waits safely on your phone. Your watch shows what's pending."),
    Caption(a: V(M(22)) - 1.6, b: FIND, title: "Signal's back. It sends itself.", sub: "No retries, no tapping, nothing lost."),
    Caption(a: FIND, b: PRIV, title: "Find it later.", sub: "Search, pin and export every thought as Markdown."),
    Caption(a: PRIV, b: OUTRO, title: "Private by design.", sub: "Built for other people to trust, not just its maker."),
]
let previewWin = (V(M(6)) - 0.3, V(M(16)))
let lockedWin = (V(M(1)) - 0.2, V(M(5)) + 0.2)

// MARK: - Drawing helpers

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func C(_ hex: UInt32, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: CGFloat(a))
}
func NC(_ hex: UInt32, _ a: Double = 1) -> NSColor { NSColor(cgColor: C(hex, a))! }

let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)   // top-left origin
ctx.interpolationQuality = .high
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

func drawImage(_ img: CGImage, _ r: CGRect, alpha: Double = 1) {
    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
    ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
    ctx.restoreGState()
}

func glow(_ c: CGPoint, _ r: Double, _ hex: UInt32, _ a: Double) {
    let g = CGGradient(colorsSpace: cs, colors: [C(hex, a), C(hex, a * 0.35), C(hex, 0)] as CFArray, locations: [0, 0.45, 1])!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: CGFloat(r), options: [])
}

@discardableResult
func text(_ s: String, _ font: NSFont, _ color: NSColor, _ x: Double, _ y: Double, _ width: Double,
          alpha: Double = 1, kern: Double = 0, align: NSTextAlignment = .left, lineSpacing: Double = 0) -> Double {
    let ps = NSMutableParagraphStyle(); ps.alignment = align; ps.lineSpacing = CGFloat(lineSpacing)
    let a = NSAttributedString(string: s, attributes: [
        .font: font, .foregroundColor: color.withAlphaComponent(color.alphaComponent * CGFloat(alpha)),
        .kern: kern, .paragraphStyle: ps,
    ])
    let r = a.boundingRect(with: NSSize(width: width, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    a.draw(with: NSRect(x: x, y: y, width: width, height: Double(ceil(r.height)) + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
    return Double(ceil(r.height))
}

func symbol(_ name: String, _ r: CGRect, _ hex: UInt32, alpha: Double, weight: NSFont.Weight = .medium) {
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
    let cfg = NSImage.SymbolConfiguration(pointSize: r.height, weight: weight).applying(.init(paletteColors: [NC(hex)]))
    guard let img = base.withSymbolConfiguration(cfg) else { return }
    let s = img.size, k = min(r.width / s.width, r.height / s.height)
    let rr = NSRect(x: r.midX - s.width * k / 2, y: r.midY - s.height * k / 2, width: s.width * k, height: s.height * k)
    img.draw(in: rr, from: .zero, operation: .sourceOver, fraction: CGFloat(alpha), respectFlipped: true, hints: nil)
}

func pill(_ r: CGRect, fill: CGColor?, stroke: CGColor?, lw: Double = 1.5) {
    let p = CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)
    if let f = fill { ctx.addPath(p); ctx.setFillColor(f); ctx.fillPath() }
    if let s = stroke { ctx.addPath(p); ctx.setStrokeColor(s); ctx.setLineWidth(CGFloat(lw)); ctx.strokePath() }
}

let fTitle = NSFont.systemFont(ofSize: 54, weight: .bold)
let fSub = NSFont.systemFont(ofSize: 25, weight: .regular)
let fKicker = NSFont.systemFont(ofSize: 17, weight: .semibold)
let fSmall = NSFont.systemFont(ofSize: 17, weight: .semibold)
let fTiny = NSFont.systemFont(ofSize: 15, weight: .regular)

// MARK: - Layout

struct Layout { var watchC: CGPoint; var watchS: Double; var watchA: Double; var phoneC: CGPoint; var phoneS: Double; var phoneA: Double }
func layout(_ v: Double) -> Layout {
    var L = Layout(watchC: CGPoint(x: 1010, y: 556), watchS: 0.9, watchA: 1, phoneC: CGPoint(x: 1588, y: 556), phoneS: 1, phoneA: 1)
    let rise = ramp(v, 3.3, 4.7)
    L.watchA = rise; L.phoneA = ramp(v, 3.6, 5.0)
    L.watchC.y += (1 - rise) * 60; L.phoneC.y += (1 - ramp(v, 3.6, 5.0)) * 60
    let f = ramp(v, FIND, FIND + 1.1)          // library: phone to centre stage
    L.watchA *= 1 - ramp(v, FIND, FIND + 0.6)
    L.watchS -= 0.12 * f
    L.phoneC.x += (1180 - 1588) * f
    L.phoneS += 0.12 * f
    L.phoneA *= 1 - ramp(v, PRIV - 0.2, PRIV + 0.5)
    return L
}
func watchRect(_ L: Layout) -> CGRect {
    let w = 631 * L.watchS, h = 874 * L.watchS
    return CGRect(x: L.watchC.x - w / 2, y: L.watchC.y - h / 2, width: w, height: h)
}
func inWatch(_ L: Layout, _ p: CGPoint) -> CGPoint {
    let r = watchRect(L); return CGPoint(x: r.minX + p.x * L.watchS, y: r.minY + p.y * L.watchS)
}
let PH = 790.0
func phoneScreenRect(_ L: Layout) -> CGRect {
    let h = PH * L.phoneS, w = h * 1206 / 2622
    return CGRect(x: L.phoneC.x - w / 2, y: L.phoneC.y - h / 2, width: w, height: h)
}

// MARK: - Scene pieces

func drawBackground(_ v: Double) {
    let g = CGGradient(colorsSpace: cs, colors: [C(0x0B1022), C(0x05060D)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
    glow(CGPoint(x: 1000 + 50 * sin(v * 0.21), y: 520 + 35 * cos(v * 0.17)), 700, 0x5B4BDB, 0.22)
    glow(CGPoint(x: 1620 + 40 * cos(v * 0.19), y: 620 + 45 * sin(v * 0.23)), 600, 0x15A3A0, 0.14)
    glow(CGPoint(x: 260 + 30 * sin(v * 0.13), y: 220), 560, 0x3A57D6, 0.10)
    let vg = CGGradient(colorsSpace: cs, colors: [C(0x000000, 0), C(0x000000, 0.55)] as CFArray, locations: [0.55, 1])!
    ctx.drawRadialGradient(vg, startCenter: CGPoint(x: 960, y: 540), startRadius: 0, endCenter: CGPoint(x: 960, y: 540), endRadius: 1150, options: [])
}

func drawWatch(_ v: Double, _ L: Layout) {
    guard L.watchA > 0.001 else { return }
    let tour = clamp(v - INTRO + TS, TS, tourEnd)
    var r = watchRect(L)
    let shaking = buzzOn(v)
    if shaking { r.origin.x += CGFloat(2.6 * sin(v * 2 * .pi * 38)) }
    ctx.saveGState()
    ctx.setAlpha(CGFloat(L.watchA))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 60, color: C(0x000000, 0.7))
    let d = CGRect(x: r.minX + dispInBezel.minX * L.watchS, y: r.minY + dispInBezel.minY * L.watchS,
                   width: dispInBezel.width * L.watchS, height: dispInBezel.height * L.watchS)
    drawImage(bezel, r)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.saveGState()
    ctx.addEllipse(in: d.insetBy(dx: 1, dy: 1)); ctx.clip()
    ctx.setFillColor(C(0x000000)); ctx.fill(d)
    drawImage(watchScreen(tour: tour), d)
    // glass sheen
    let sheen = CGGradient(colorsSpace: cs, colors: [C(0xFFFFFF, 0.07), C(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: d.minX, y: d.minY), end: CGPoint(x: d.midX, y: d.midY), options: [])
    ctx.restoreGState()
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    if shaking {   // haptic: ripples either side of the watch
        for side in [-1.0, 1.0] {
            for k in 0..<3 {
                let x = r.midX + CGFloat(side * (330 + Double(k) * 18) * L.watchS)
                ctx.setStrokeColor(C(0xFFB86B, 0.75 - Double(k) * 0.2)); ctx.setLineWidth(3); ctx.setLineCap(.round)
                ctx.addArc(center: CGPoint(x: x - CGFloat(side * 60), y: r.midY), radius: 60,
                           startAngle: side > 0 ? -0.5 : .pi - 0.5, endAngle: side > 0 ? 0.5 : .pi + 0.5, clockwise: false)
                ctx.strokePath()
            }
        }
    }
    // button presses
    for (t, b) in presses where v >= t && v < t + 1.3 {
        let p = inWatch(L, btnPos(b)), e = (v - t) / 0.6
        if e < 1 {
            ctx.setStrokeColor(C(0x7FD1FF, (1 - e) * 0.9)); ctx.setLineWidth(3)
            let rr = 16 + 46 * e
            ctx.strokeEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: 2 * rr, height: 2 * rr))
        }
        glow(p, 46, 0x7FD1FF, 0.55 * (1 - ramp(v, t, t + 0.9)))
        let a = win(v, t, t + 1.3, 0.12, 0.35)
        let label = b == .start ? "START" : (b == .up ? "UP" : "DOWN")
        let w = Double(label.count) * 13 + 34
        let x = b == .start ? p.x + 34 : p.x - 34 - w
        pill(CGRect(x: x, y: p.y - 17, width: w, height: 34), fill: C(0x7FD1FF, 0.95 * a), stroke: nil)
        text(label, NSFont.systemFont(ofSize: 15, weight: .bold), NC(0x06121C), x, p.y - 10, w, alpha: a, kern: 1.2, align: .center)
    }
}

func drawPhone(_ v: Double, _ L: Layout) {
    guard L.phoneA > 0.001 else { return }
    let s = phoneScreenRect(L), k = s.width / 1206
    let bez = 11 * L.phoneS
    let body = s.insetBy(dx: -bez, dy: -bez)
    ctx.saveGState()
    ctx.setAlpha(CGFloat(L.phoneA))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    // body
    ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 60, color: C(0x000000, 0.7))
    let bp = CGPath(roundedRect: body, cornerWidth: 62 * L.phoneS, cornerHeight: 62 * L.phoneS, transform: nil)
    ctx.addPath(bp); ctx.setFillColor(C(0x1B1C22)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(bp); ctx.setStrokeColor(C(0x5A5C68)); ctx.setLineWidth(2); ctx.strokePath()
    for (y, h) in [(0.2, 0.05), (0.28, 0.09), (0.39, 0.09)] {   // side buttons
        ctx.setFillColor(C(0x2C2D35))
        ctx.fill(CGRect(x: body.minX - 3, y: body.minY + body.height * y, width: 3, height: body.height * h))
    }
    ctx.fill(CGRect(x: body.maxX, y: body.minY + body.height * 0.3, width: 3, height: body.height * 0.13))
    // screen
    ctx.saveGState()
    let sp = CGPath(roundedRect: s, cornerWidth: 52 * L.phoneS, cornerHeight: 52 * L.phoneS, transform: nil)
    ctx.addPath(sp); ctx.clip()
    var cur = phoneStates[0], prev = phoneStates[0]
    for st in phoneStates where st.0 <= v { prev = cur; cur = st }
    let p = ramp(v, cur.0, cur.0 + 0.45)
    if p < 1 { drawImage(phone[prev.1]!, s) }
    drawImage(phone[cur.1]!, s, alpha: p)
    for (t, rects, hex) in highlights where v >= t && v < t + 3.2 {
        let a = win(v, t + 0.2, t + 3.2, 0.3, 0.8)
        for r0 in rects {
            let r = CGRect(x: s.minX + r0.minX * k, y: s.minY + r0.minY * k, width: r0.width * k, height: r0.height * k).insetBy(dx: -3, dy: -3)
            let path = CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil)
            ctx.addPath(path); ctx.setFillColor(C(hex, 0.12 * a)); ctx.fillPath()
            ctx.addPath(path); ctx.setStrokeColor(C(hex, 0.9 * a)); ctx.setLineWidth(2.5); ctx.strokePath()
        }
    }
    // locked in a pocket: dim the screen while the watch records
    let lock = win(v, lockedWin.0, lockedWin.1, 0.4, 0.5)
    if lock > 0 {
        ctx.setFillColor(C(0x05060B, 0.93 * lock)); ctx.fill(s)
        symbol("lock.fill", CGRect(x: s.midX - 22, y: s.minY + s.height * 0.36, width: 44, height: 44), 0xFFFFFF, alpha: lock * 0.9)
        text("Locked", NSFont.systemFont(ofSize: 26, weight: .semibold), NC(0xFFFFFF), s.minX, s.minY + s.height * 0.36 + 58, s.width, alpha: lock, align: .center)
        let pulse = 0.6 + 0.4 * sin(v * 5)
        pill(CGRect(x: s.midX - 95, y: s.minY + s.height * 0.36 + 104, width: 190, height: 36), fill: C(0xFF9F0A, 0.16 * lock), stroke: C(0xFF9F0A, 0.6 * lock))
        ctx.setFillColor(C(0xFF9F0A, lock * pulse)); ctx.fillEllipse(in: CGRect(x: s.midX - 76, y: s.minY + s.height * 0.36 + 117, width: 10, height: 10))
        text("Mic armed", NSFont.systemFont(ofSize: 16, weight: .semibold), NC(0xFFC069), s.midX - 58, s.minY + s.height * 0.36 + 112, 150, alpha: lock)
    }
    ctx.restoreGState()
    // Dynamic Island
    let iw = 126 * k * 3, ih = 37 * k * 3
    pill(CGRect(x: s.midX - iw / 2, y: s.minY + 11 * k * 3, width: iw, height: ih), fill: C(0x000000), stroke: nil)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func bez(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    let u = 1 - t
    return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
}
func drawBeams(_ v: Double, _ L: Layout) {
    guard v < FIND else { return }
    let wA = inWatch(L, CGPoint(x: 545, y: 250))
    let sr = phoneScreenRect(L)
    let pA = CGPoint(x: sr.minX - 4, y: sr.minY + 120)
    let pTop = CGPoint(x: sr.midX - 40, y: sr.minY - 16)
    let cloud = CGPoint(x: 1300, y: 92)
    // cloud appears around transcription
    var cloudA = 0.0
    for (t, b) in beams where b == .p2c || b == .c2p || b == .fail { cloudA = max(cloudA, win(v, t - 0.35, t + 1.25, 0.3, 0.4)) }
    if cloudA > 0 {
        glow(cloud, 80, 0x7FA8FF, 0.25 * cloudA)
        symbol("cloud.fill", CGRect(x: cloud.x - 36, y: cloud.y - 26, width: 72, height: 52), 0xDCE6FF, alpha: cloudA * 0.95)
        text("speech → text", fTiny, NC(0xAFC2EE), cloud.x - 120, cloud.y + 30, 240, alpha: cloudA, align: .center)
    }
    for (t, b) in beams where v >= t - 0.05 && v < t + BEAM_DUR + 0.35 {
        var a: CGPoint, c: CGPoint, e: CGPoint, hex: UInt32 = 0x7FD1FF
        switch b {
        case .w2p: a = wA; e = pA
        case .p2w: a = pA; e = wA; hex = 0x9DF5C8
        case .p2c, .fail: a = pTop; e = cloud
        case .c2p: a = cloud; e = pTop; hex = 0x9DF5C8
        }
        if b == .fail { hex = 0xFF6B6B }
        c = CGPoint(x: (a.x + e.x) / 2, y: min(a.y, e.y) - 110)
        let prog = clamp((v - t) / BEAM_DUR)
        let limit = b == .fail ? 0.55 : 1.0
        let fade = 1 - ramp(v, t + BEAM_DUR, t + BEAM_DUR + 0.35)
        // faint path
        ctx.setStrokeColor(C(hex, 0.22 * fade)); ctx.setLineWidth(2); ctx.setLineDash(phase: 0, lengths: [4, 7])
        ctx.move(to: a); ctx.addQuadCurve(to: bez(a, c, e, limit), control: bez(a, c, e, limit / 2)); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let head = min(prog, limit)
        for i in 0..<14 {
            let tt = head - Double(i) * 0.022
            if tt < 0 { break }
            let q = bez(a, c, e, tt), rr = 7.0 - Double(i) * 0.4
            ctx.setFillColor(C(hex, (1 - Double(i) / 14) * fade))
            ctx.fillEllipse(in: CGRect(x: q.x - rr, y: q.y - rr, width: 2 * rr, height: 2 * rr))
        }
        glow(bez(a, c, e, head), 34, hex, 0.6 * fade)
        if b == .fail && prog >= limit {
            let q = bez(a, c, e, limit)
            symbol("xmark.circle.fill", CGRect(x: q.x - 18, y: q.y - 18, width: 36, height: 36), 0xFF6B6B, alpha: fade)
            text("no signal", fTiny, NC(0xFF9B9B), q.x - 80, q.y + 22, 160, alpha: fade, align: .center)
        }
    }
    // Bluetooth label between the devices during the capture scenes
    let bt = win(v, INTRO, FIND, 0.6, 0.4)
    if bt > 0 {
        let x = (watchRect(L).maxX + sr.minX) / 2
        symbol("antenna.radiowaves.left.and.right", CGRect(x: x - 15, y: 828, width: 30, height: 22), 0x6F7FA8, alpha: bt * 0.8)
        text("Bluetooth", fTiny, NC(0x6F7FA8), x - 80, 856, 160, alpha: bt * 0.8, align: .center)
    }
}

func drawCaptions(_ v: Double) {
    let x = 110.0, w = 500.0
    for ch in chapters where v >= ch.a && v < ch.b {
        let a = win(v, ch.a, ch.b, 0.4, 0.3)
        ctx.setFillColor(C(0x8F8CFF, a)); ctx.fill(CGRect(x: x, y: 345, width: 34, height: 3))
        text(ch.kicker, fKicker, NC(0xA9A6FF), x + 48, 334, 420, alpha: a, kern: 2.5)
    }
    for c in captions where v >= c.a && v < c.b {
        let a = win(v, c.a, c.b, 0.35, 0.25)
        let dy = (1 - ramp(v, c.a, c.a + 0.5)) * 18
        let th = text(c.title, fTitle, NC(0xFFFFFF), x, 378 + dy, w, alpha: a, kern: -0.8)
        text(c.sub, fSub, NC(0xA7ADC6), x, 378 + dy + th + 14, w - 20, alpha: a, lineSpacing: 5)
    }
    let pa = win(v, previewWin.0, previewWin.1, 0.5, 0.4)
    if pa > 0 {
        let r = CGRect(x: x, y: 690, width: 470, height: 88)
        let p = CGPath(roundedRect: r, cornerWidth: 16, cornerHeight: 16, transform: nil)
        ctx.addPath(p); ctx.setFillColor(C(0xF5A524, 0.08 * pa)); ctx.fillPath()
        ctx.addPath(p); ctx.setStrokeColor(C(0xF5A524, 0.55 * pa)); ctx.setLineWidth(1.5); ctx.strokePath()
        text("PREVIEW", NSFont.systemFont(ofSize: 14, weight: .bold), NC(0xF5B54A), x + 20, 703, 200, alpha: pa, kern: 2)
        text("A sample flow on the watch. Nothing is sent yet; real agents connect next.", fTiny, NC(0xE9D3A8), x + 20, 725, 440, alpha: pa)
    }
}

func drawIntro(_ v: Double) {
    let a = win(v, 0.3, 3.6, 0.9, 0.6)
    guard a > 0 else { return }
    let dy = (1 - ramp(v, 0.3, 1.5)) * 20
    glow(CGPoint(x: 960, y: 470), 420, 0x6D5BFF, 0.22 * a)
    text("AgentFlow", NSFont.systemFont(ofSize: 112, weight: .heavy), NC(0xFFFFFF), 0, 380 + dy, 1920, alpha: a, kern: -3, align: .center)
    text("Your Garmin, now a voice remote for AI.", NSFont.systemFont(ofSize: 34, weight: .regular), NC(0xB9BEDA), 0, 528 + dy, 1920,
         alpha: win(v, 0.9, 3.6, 0.8, 0.6), align: .center)
}

func drawPrivacy(_ v: Double) {
    guard v > PRIV - 0.5 && v < OUTRO + 0.3 else { return }
    let cards: [(String, String, String)] = [
        ("waveform.slash", "Audio deleted after transcription", "Raw recordings never stay on the server."),
        ("eye.slash.fill", "The server forgets your words", "Text is erased the moment your phone has it."),
        ("iphone", "Your Thoughts live on your phone", "No cloud library. Export only when you choose."),
        ("lock.shield.fill", "Paired, expiring, revocable access", "Per-device tokens, HTTPS only, every action audited."),
    ]
    for (i, c) in cards.enumerated() {
        let t0 = PRIV + 0.4 + Double(i) * 0.35
        let a = win(v, t0, OUTRO, 0.5, 0.4)
        guard a > 0 else { continue }
        let col = i % 2, row = i / 2
        let r = CGRect(x: 760 + Double(col) * 540, y: 300 + Double(row) * 250 + (1 - ramp(v, t0, t0 + 0.6)) * 24, width: 500, height: 210)
        let p = CGPath(roundedRect: r, cornerWidth: 26, cornerHeight: 26, transform: nil)
        ctx.addPath(p); ctx.setFillColor(C(0xFFFFFF, 0.045 * a)); ctx.fillPath()
        ctx.addPath(p); ctx.setStrokeColor(C(0xFFFFFF, 0.12 * a)); ctx.setLineWidth(1.2); ctx.strokePath()
        glow(CGPoint(x: r.minX + 70, y: r.minY + 70), 70, 0x7C6CFF, 0.35 * a)
        symbol(c.0, CGRect(x: r.minX + 44, y: r.minY + 44, width: 52, height: 52), 0xCFCBFF, alpha: a)
        let th = text(c.1, NSFont.systemFont(ofSize: 26, weight: .semibold), NC(0xFFFFFF), r.minX + 40, r.minY + 116, r.width - 70, alpha: a)
        text(c.2, NSFont.systemFont(ofSize: 19), NC(0xA7ADC6), r.minX + 40, r.minY + 122 + th, r.width - 70, alpha: a)
    }
}

func drawOutro(_ v: Double) {
    guard v > OUTRO - 0.2 else { return }
    let a = ramp(v, OUTRO, OUTRO + 1.0) * (1 - ramp(v, TOTAL - 0.8, TOTAL))
    glow(CGPoint(x: 960, y: 450), 460, 0x6D5BFF, 0.25 * a)
    text("AgentFlow", NSFont.systemFont(ofSize: 112, weight: .heavy), NC(0xFFFFFF), 0, 330, 1920, alpha: a, kern: -3, align: .center)
    text("Speak it. It's handled.", NSFont.systemFont(ofSize: 38, weight: .medium), NC(0xD6D3FF), 0, 478, 1920,
         alpha: a * ramp(v, OUTRO + 0.5, OUTRO + 1.4), align: .center)
    text("Working today on a Forerunner 265 with an iPhone.  Claude agents are next.", NSFont.systemFont(ofSize: 24), NC(0xA7ADC6),
         0, 560, 1920, alpha: a * ramp(v, OUTRO + 1.0, OUTRO + 1.9), align: .center)
    text("Real app screens from the Garmin Connect IQ and iOS simulators, with sample data. Agent steps shown are a preview.",
         fTiny, NC(0x6B7190), 0, 1000, 1920, alpha: a * ramp(v, OUTRO + 1.2, OUTRO + 2.0), align: .center)
}

func render(_ v: Double) {
    drawBackground(v)
    let L = layout(v)
    drawBeams(v, L)
    drawWatch(v, L)
    drawPhone(v, L)
    drawCaptions(v)
    drawIntro(v)
    drawPrivacy(v)
    drawOutro(v)
}

// MARK: - Soundtrack

func writeAudio() {
    let sr = 48000.0, n = Int(TOTAL * sr)
    var buf = [Float](repeating: 0, count: n)
    func midi(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }
    // pad: Cmaj9 · Am9 · Fmaj9 · Gsus, 4 s each, soft sines with gentle movement
    let chords: [[Double]] = [[48, 55, 64, 71, 74], [45, 52, 60, 67, 71], [41, 48, 57, 64, 67], [43, 50, 59, 62, 69]]
    let seg = 4.0
    for i in 0..<n {
        let t = Double(i) / sr
        let ci = Int(t / seg) % 4, nx = (ci + 1) % 4
        let x = (t.truncatingRemainder(dividingBy: seg)) / seg
        let mix = x > 0.8 ? ease((x - 0.8) / 0.2) : 0
        var s = 0.0
        for (k, m) in chords[ci].enumerated() {
            let f = midi(m), f2 = midi(chords[nx][k])
            let lfo = 0.85 + 0.15 * sin(2 * .pi * (0.11 + Double(k) * 0.03) * t + Double(k))
            s += ((1 - mix) * sin(2 * .pi * f * t) + mix * sin(2 * .pi * f2 * t)) * lfo * (k == 0 ? 0.9 : 0.55)
        }
        let env = ramp(t, 0, 3.0) * (1 - ramp(t, TOTAL - 3.5, TOTAL))
        buf[i] = Float(s * 0.04 * env)
    }
    func add(_ start: Double, _ dur: Double, _ f: (Double) -> Double) {
        let a = Int(start * sr), b = min(n, Int((start + dur) * sr))
        guard a >= 0, a < b else { return }
        for i in a..<b { buf[i] += Float(f(Double(i - a) / sr)) }
    }
    for (t, _) in presses {   // button click
        add(t, 0.03) { x in (Double.random(in: -1...1) * 0.5 + sin(2 * .pi * 2400 * x)) * exp(-x * 220) * 0.12 }
    }
    for (t, p) in buzzes {    // haptic buzz, same rhythm as on the wrist
        var s = t
        for (i, ms) in p.enumerated() {
            let d = ms / 1000
            if i % 2 == 0 {
                add(s, d) { x in
                    let e = min(1, x / 0.008) * min(1, (d - x) / 0.012)
                    return (sin(2 * .pi * 165 * x) + 0.33 * sin(2 * .pi * 495 * x) + 0.2 * sin(2 * .pi * 825 * x)) * e * 0.16
                }
            }
            s += d
        }
    }
    for (t, b) in beams where b == .p2w {   // text arrives: soft two-note chime
        for (k, m) in [88.0, 95.0].enumerated() {
            add(t + BEAM_DUR + Double(k) * 0.09, 0.9) { x in sin(2 * .pi * midi(m) * x) * exp(-x * 5) * 0.045 }
        }
    }
    for (t, b) in beams where b == .fail {
        add(t + BEAM_DUR * 0.55, 0.35) { x in sin(2 * .pi * 220 * x) * exp(-x * 9) * 0.06 }
    }
    // 16-bit WAV
    var d = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
    d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
    u32(16); u16(1); u16(1); u32(48000); u32(96000); u16(2); u16(16)
    d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
    var pcm = [Int16](repeating: 0, count: n)
    for i in 0..<n { pcm[i] = Int16(max(-1, min(1, tanh(Double(buf[i]) * 1.2))) * 32000) }
    pcm.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
    try! d.write(to: URL(fileURLWithPath: audioPath))
}

// MARK: - Main

if let dir = stillsDir {
    for t in stillTimes {
        render(t)
        let img = ctx.makeImage()!
        let rep = NSBitmapImageRep(cgImage: img)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/still-%05.1f.png", dir, t)))
    }
    FileHandle.standardError.write("stills written; TOTAL=\(TOTAL)\n".data(using: .utf8)!)
    exit(0)
}

writeAudio()
let out = FileHandle.standardOutput
let count = Int(TOTAL * FPS)
for f in 0..<count {
    render(Double(f) / FPS)
    out.write(Data(bytesNoCopy: ctx.data!, count: W * H * 4, deallocator: .none))
    if f % 150 == 0 { FileHandle.standardError.write("frame \(f)/\(count)\n".data(using: .utf8)!) }
}
