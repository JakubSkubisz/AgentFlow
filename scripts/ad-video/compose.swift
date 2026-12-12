// AgentFlow ad, "A day with AgentFlow": compositor.
//
// Inputs (made by scripts/ad-video/make-ad.sh):
//   <work>/watch/*.png + frames.txt   timestamped captures of the Connect IQ simulator running
//                                     the watch app's ad script (AdTour.mc)
//   <work>/monkeydo.log               "AD n" markers with timestamps
//   <work>/phone/*.png                iPhone simulator screenshots (DemoMode ad0…ad5)
// Output: raw BGRA frames on stdout (piped into ffmpeg) and a WAV soundtrack.
// The Mac windows and the AI-app chat are drawn here as illustrations, and the ad says so.
//
// Usage: compose <work> <bezel.png> <audio.wav> [stills dir t1,t2,...]
import AppKit
import CoreGraphics
import Foundation
import ImageIO

let W = 1920, H = 1080, FPS = 30.0
let args = CommandLine.arguments
let capDir = args[1], bezelPath = args[2], audioPath = args[3]
let stillsDir: String? = args.count > 5 ? args[4] : nil
let stillTimes: [Double] = args.count > 5 ? args[5].split(separator: ",").map { Double($0)! } : []

func loadImage(_ path: String) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    return CGImageSourceCreateImageAtIndex(src, 0, nil)!
}

var marks = [Int: Double]()
for line in try! String(contentsOfFile: capDir + "/monkeydo.log", encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: " ")
    if p.count >= 3, p[1] == "AD", let i = Int(p[2]) { marks[i] = Double(p[0])! }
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

// MARK: - Drawing helpers (as in scripts/demo-video/compose.swift)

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

// MARK: - Inputs

let dispInBezel = CGRect(x: 114, y: 231, width: 416, height: 416)
let dispInCapture = CGRect(x: 228, y: 518, width: 832, height: 832)
let bezel = cutOutBezel(loadImage(bezelPath))
let phoneShots = ["list0", "list1", "detail1", "list2", "detail2", "list3", "detail3", "list4", "list5"]
var phone = [String: CGImage]()
for n in phoneShots { phone[n] = loadImage("\(capDir)/phone/\(n).png") }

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

let INTRO = 6.2
let TS = M(1) - 0.9                       // tour time shown when the first scene starts
func V(_ t: Double) -> Double { INTRO + t - TS }
func VM(_ i: Int) -> Double { V(M(i)) }
let tourEnd = M(32)
let CHAT = V(tourEnd) + 0.2, PRIV = CHAT + 14.0, OUTRO = PRIV + 7.5, TOTAL = OUTRO + 6.8

func clamp(_ x: Double, _ a: Double = 0, _ b: Double = 1) -> Double { min(max(x, a), b) }
func ease(_ x: Double) -> Double { let c = clamp(x); return c * c * (3 - 2 * c) }
func ramp(_ v: Double, _ a: Double, _ b: Double) -> Double { ease((v - a) / (b - a)) }
func win(_ v: Double, _ a: Double, _ b: Double, _ fi: Double = 0.35, _ fo: Double = 0.3) -> Double {
    ramp(v, a, a + fi) * (1 - ramp(v, b - fo, b))
}
func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

// The four voice scenes: first tour step of each, and what was said.
struct Scene { let first: Int; let said: String; let cmd: String; let color: UInt32; let dest: String; let icon: String }
let NOTION: UInt32 = 0x5EE0C0, CLAUDE: UInt32 = 0xFF9A6B, CODE: UInt32 = 0xB3A6FF, MAC: UInt32 = 0x7FD1FF
let scenes = [
    Scene(first: 1, said: "Notion, offsite idea: a sunrise trail run, then breakfast together at the lake.", cmd: "Notion,", color: NOTION, dest: "Notion page", icon: "doc.text.fill"),
    Scene(first: 8, said: "Claude, what should I eat after a tempo run?", cmd: "Claude,", color: CLAUDE, dest: "Claude", icon: "sparkles"),
    Scene(first: 15, said: "Ask Claude Code to fix the failing login test.", cmd: "Ask Claude Code", color: CODE, dest: "", icon: ""),
    Scene(first: 26, said: "Type on my Mac: Hi Sam, running ten minutes late. Start without me.", cmd: "Type on my Mac:", color: MAC, dest: "", icon: ""),
]
// Tour steps within a scene: +0 START, +1 listening, +2 stop, +3 review, +4 send, then the answer.
let answerStep = [6, 13, 24, 31]

enum Btn { case start }
let startPos = CGPoint(x: 571, y: 308)
var pressesTour: [Double] = []
for s in scenes { pressesTour += [M(s.first), M(s.first + 2), M(s.first + 4)] }
pressesTour += [M(22), M(23)]
let presses = pressesTour.map { V($0) }

let LISTENING = [100.0], READY = [90.0, 150, 90], APPROVAL = [120.0, 150, 120, 150, 120], DONE = [450.0]
var buzzes: [(Double, [Double])] = []
for (k, s) in scenes.enumerated() {
    buzzes += [(VM(s.first + 1), LISTENING), (VM(s.first + 3), READY), (VM(answerStep[k]), DONE)]
}
buzzes.append((VM(21), APPROVAL))
func buzzOn(_ v: Double) -> Bool {
    for (s, p) in buzzes where v >= s && v < s + 1.2 {
        var t = s
        for (i, ms) in p.enumerated() { let e = t + ms / 1000; if i % 2 == 0, v >= t, v < e { return true }; t = e }
    }
    return false
}

enum Beam { case w2p, p2w, p2c, c2p, p2d, d2p }
var beams: [(Double, Beam)] = []
for (k, s) in scenes.enumerated() {
    let stop = VM(s.first + 2), review = VM(s.first + 3), send = VM(s.first + 4), ans = VM(answerStep[k])
    beams += [(stop, .w2p), (stop + 0.45, .p2c), (stop + 0.9, .c2p), (review - 0.45, .p2w)]
    beams += [(send, .w2p), (send + 0.45, .p2d), (ans - 0.9, .d2p), (ans - 0.45, .p2w)]
}
beams += [(VM(21) - 0.9, .d2p), (VM(21) - 0.45, .p2w), (VM(23), .w2p), (VM(23) + 0.45, .p2d)]
let BEAM_DUR = 0.45

// Phone screens over time, with a highlight on what just changed (screenshot pixels).
let rowTwo = CGRect(x: 49, y: 1074, width: 1108, height: 268)
let rowOne = CGRect(x: 49, y: 1074, width: 1108, height: 204)
let routeBox = CGRect(x: 49, y: 372, width: 1108, height: 250)
struct PhoneState { let t: Double; let shot: String; let hl: CGRect?; let color: UInt32 }
var phoneStates: [PhoneState] = [PhoneState(t: -1, shot: "list0", hl: nil, color: 0)]
phoneStates += [
    PhoneState(t: VM(6) - 0.3, shot: "list1", hl: rowTwo, color: NOTION),
    PhoneState(t: VM(6) + 1.6, shot: "detail1", hl: routeBox, color: NOTION),
    PhoneState(t: VM(8) - 0.3, shot: "list1", hl: nil, color: 0),
    PhoneState(t: VM(13) - 0.3, shot: "list2", hl: rowOne, color: CLAUDE),
    PhoneState(t: VM(13) + 1.5, shot: "detail2", hl: nil, color: CLAUDE),
    PhoneState(t: VM(15) - 0.3, shot: "list2", hl: nil, color: 0),
    PhoneState(t: VM(24) - 0.3, shot: "list3", hl: rowOne, color: CODE),
    PhoneState(t: VM(24) + 1.3, shot: "detail3", hl: nil, color: CODE),
    PhoneState(t: VM(26) - 0.3, shot: "list3", hl: nil, color: 0),
    PhoneState(t: VM(31) - 0.3, shot: "list4", hl: rowTwo, color: MAC),
    PhoneState(t: CHAT + 9.6, shot: "list5", hl: rowOne, color: 0xE07BFF),
]
let lockWins: [(Double, Double)] = scenes.map { (VM($0.first) - 0.2, VM($0.first + 2) + 0.35) }

// Mac window lines for Claude Code (scene 3).
let codeLines: [(Double, String, UInt32)] = [
    (VM(19) + 0.55, "› Fix the failing login test.", 0xFFFFFF),
    (VM(19) + 1.1, "● Reading src/auth/session.ts", 0xC9CCE0),
    (VM(20), "● Found it: expiry check is off by one", 0xC9CCE0),
    (VM(20) + 0.9, "✎ Edited session.ts and session.test.ts", 0xC9CCE0),
    (VM(21) - 0.6, "⏸ Waiting for your OK on the watch: npm test", 0xFFC069),
    (VM(23) + 0.6, "✓ Allowed from your watch", 0x9DF5C8),
    (VM(23) + 1.3, "● npm test   148 passed", 0xC9CCE0),
    (VM(24) - 0.5, "✓ Done. Report sent to your phone.", 0x9DF5C8),
]
let typed = "Hi Sam, running ten minutes late. Start without me."
let typeStart = VM(30) + 0.5, typeDur = 1.05

struct Caption { let a: Double, b: Double, title: String, sub: String }
struct Chapter { let a: Double, b: Double, kicker: String, color: UInt32 }
let chapters = [
    Chapter(a: INTRO - 0.4, b: VM(8) - 0.4, kicker: "6:42 AM  ·  TEMPO RUN", color: NOTION),
    Chapter(a: VM(8) - 0.4, b: VM(15) - 0.4, kicker: "8:10 AM  ·  COOLDOWN", color: CLAUDE),
    Chapter(a: VM(15) - 0.4, b: VM(26) - 0.4, kicker: "10:30 AM  ·  AWAY FROM THE DESK", color: CODE),
    Chapter(a: VM(26) - 0.4, b: CHAT, kicker: "1:15 PM  ·  WALKING TO LUNCH", color: MAC),
    Chapter(a: CHAT, b: PRIV, kicker: "6:30 PM  ·  BACK HOME", color: 0xE07BFF),
    Chapter(a: PRIV, b: OUTRO, kicker: "YOU STAY IN CONTROL", color: 0xA9A6FF),
]
let captions = [
    Caption(a: INTRO - 0.4, b: VM(3), title: "Mid-run? Just say it.", sub: "Press START and talk. Your iPhone listens from your pocket."),
    Caption(a: VM(3), b: VM(5), title: "Say where it goes.", sub: "Start with \"Notion,\" and Review shows the destination. Nothing leaves until you press START."),
    Caption(a: VM(5), b: VM(8) - 0.4, title: "A page, written on the run.", sub: "Saved to Notion, and kept in your Thoughts."),
    Caption(a: VM(8) - 0.4, b: VM(12), title: "Ask Claude anything.", sub: "Start with \"Claude,\" then ask."),
    Caption(a: VM(12), b: VM(15) - 0.4, title: "The answer, on your wrist.", sub: "The short version on the watch. The full one on your phone."),
    Caption(a: VM(15) - 0.4, b: VM(19), title: "Put Claude Code to work.", sub: "It runs on your Mac, with your own Claude account."),
    Caption(a: VM(19), b: VM(21), title: "Follow along from anywhere.", sub: "Each step shows up on your watch as it happens."),
    Caption(a: VM(21), b: VM(24), title: "Nothing risky without you.", sub: "It asks before running commands. Allow takes two presses."),
    Caption(a: VM(24), b: VM(26) - 0.4, title: "Done before you're back.", sub: "The full report waits on your phone."),
    Caption(a: VM(26) - 0.4, b: VM(30), title: "Type without typing.", sub: "Start with \"Type on my Mac,\" then say the words."),
    Caption(a: VM(30), b: CHAT, title: "It lands at your cursor.", sub: "In whatever app is open on your Mac."),
    Caption(a: CHAT, b: CHAT + 7.6, title: "Your day, searchable.", sub: "AI apps like Claude can search the thoughts you choose to sync."),
    Caption(a: CHAT + 7.6, b: PRIV, title: "And it remembers for you.", sub: "Ask an AI app to save a note. It shows up on your phone."),
    Caption(a: PRIV, b: OUTRO, title: "Private by default.", sub: "Every connection is your choice, and you can undo it."),
]

// MARK: - Style

let fTitle = NSFont.systemFont(ofSize: 56, weight: .bold)
let fSub = NSFont.systemFont(ofSize: 25, weight: .regular)
let fKicker = NSFont.systemFont(ofSize: 17, weight: .semibold)
let fTiny = NSFont.systemFont(ofSize: 15, weight: .regular)
let fMono = NSFont.monospacedSystemFont(ofSize: 17, weight: .regular)

// MARK: - Layout

struct Layout {
    var watchC = CGPoint(x: 1010, y: 556), watchS = 0.9, watchA = 1.0
    var phoneC = CGPoint(x: 1588, y: 556), phoneS = 1.0, phoneA = 1.0
    var mac = 0.0, chat = 0.0
}
let macRect = CGRect(x: 1296, y: 150, width: 584, height: 372)
let chatRect = CGRect(x: 690, y: 150, width: 640, height: 790)
func layout(_ v: Double) -> Layout {
    var L = Layout()
    let rise = ramp(v, INTRO - 0.7, INTRO + 0.4)       // after the tagline has gone
    L.watchA = rise; L.phoneA = ramp(v, INTRO - 0.5, INTRO + 0.6)
    L.watchC.y += (1 - rise) * 60; L.phoneC.y += (1 - ramp(v, INTRO - 0.5, INTRO + 0.6)) * 60
    L.mac = ramp(v, VM(15) - 0.9, VM(15) + 0.2) * (1 - ramp(v, CHAT - 0.7, CHAT + 0.2))
    L.chat = ramp(v, CHAT - 0.2, CHAT + 0.9) * (1 - ramp(v, PRIV - 0.4, PRIV + 0.3))
    // Mac scenes: the phone steps down to make room for the Mac.
    L.phoneC.x = lerp(1588, 1712, L.mac); L.phoneC.y = lerp(L.phoneC.y, 790, L.mac); L.phoneS = lerp(1, 0.56, L.mac)
    L.watchC.x = lerp(1010, 968, L.mac)
    // Evening: the watch rests, the AI app takes the middle.
    L.watchA *= 1 - ramp(v, CHAT - 0.6, CHAT + 0.2)
    L.phoneC.x = lerp(L.phoneC.x, 1610, L.chat)
    L.phoneA *= 1 - ramp(v, PRIV - 0.3, PRIV + 0.4)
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
func sceneIndex(_ v: Double) -> Int {
    var k = 0
    for (i, s) in scenes.enumerated() where v >= VM(s.first) - 0.4 { k = i }
    return k
}

// MARK: - Background, watch, phone

func drawBackground(_ v: Double) {
    let g = CGGradient(colorsSpace: cs, colors: [C(0x0B1022), C(0x05060D)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
    // The light follows the time of day: dawn teal, morning coral, midday violet, afternoon sky, evening pink.
    let tints: [UInt32] = [0x1FA38C, 0xD9774A, 0x6E5BFF, 0x2F8FD6, 0xB14FD8, 0x5B4BDB]
    var tint = tints[0]
    for (i, ch) in chapters.enumerated() where v >= ch.a - 0.5 { tint = tints[i] }
    glow(CGPoint(x: 1000 + 50 * sin(v * 0.21), y: 520 + 35 * cos(v * 0.17)), 720, 0x5B4BDB, 0.18)
    glow(CGPoint(x: 1620 + 40 * cos(v * 0.19), y: 600 + 45 * sin(v * 0.23)), 640, tint, 0.16)
    glow(CGPoint(x: 260 + 30 * sin(v * 0.13), y: 240), 560, tint, 0.10)
    let vg = CGGradient(colorsSpace: cs, colors: [C(0x000000, 0), C(0x000000, 0.55)] as CFArray, locations: [0.55, 1])!
    ctx.drawRadialGradient(vg, startCenter: CGPoint(x: 960, y: 540), startRadius: 0, endCenter: CGPoint(x: 960, y: 540), endRadius: 1150, options: [])
}

func drawWatch(_ v: Double, _ L: Layout) {
    guard L.watchA > 0.001 else { return }
    let tour = clamp(v - INTRO + TS, TS, tourEnd + 0.7)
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
    let sheen = CGGradient(colorsSpace: cs, colors: [C(0xFFFFFF, 0.07), C(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: d.minX, y: d.minY), end: CGPoint(x: d.midX, y: d.midY), options: [])
    ctx.restoreGState()
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    if shaking {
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
    for t in presses where v >= t && v < t + 1.3 {
        let p = inWatch(L, startPos), e = (v - t) / 0.6
        if e < 1 {
            ctx.setStrokeColor(C(0x7FD1FF, (1 - e) * 0.9)); ctx.setLineWidth(3)
            let rr = 16 + 46 * e
            ctx.strokeEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: 2 * rr, height: 2 * rr))
        }
        glow(p, 46, 0x7FD1FF, 0.55 * (1 - ramp(v, t, t + 0.9)))
        let a = win(v, t, t + 1.3, 0.12, 0.35)
        pill(CGRect(x: p.x + 34, y: p.y - 17, width: 99, height: 34), fill: C(0x7FD1FF, 0.95 * a), stroke: nil)
        text("START", NSFont.systemFont(ofSize: 15, weight: .bold), NC(0x06121C), p.x + 34, p.y - 10, 99, alpha: a, kern: 1.2, align: .center)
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
    ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 60, color: C(0x000000, 0.7))
    let bp = CGPath(roundedRect: body, cornerWidth: 62 * L.phoneS, cornerHeight: 62 * L.phoneS, transform: nil)
    ctx.addPath(bp); ctx.setFillColor(C(0x1B1C22)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(bp); ctx.setStrokeColor(C(0x5A5C68)); ctx.setLineWidth(2); ctx.strokePath()
    for (y, h) in [(0.2, 0.05), (0.28, 0.09), (0.39, 0.09)] {
        ctx.setFillColor(C(0x2C2D35))
        ctx.fill(CGRect(x: body.minX - 3, y: body.minY + body.height * y, width: 3, height: body.height * h))
    }
    ctx.fill(CGRect(x: body.maxX, y: body.minY + body.height * 0.3, width: 3, height: body.height * 0.13))
    ctx.saveGState()
    let sp = CGPath(roundedRect: s, cornerWidth: 52 * L.phoneS, cornerHeight: 52 * L.phoneS, transform: nil)
    ctx.addPath(sp); ctx.clip()
    var cur = phoneStates[0], prev = phoneStates[0]
    for st in phoneStates where st.t <= v { prev = cur; cur = st }
    let p = ramp(v, cur.t, cur.t + 0.45)
    if p < 1 { drawImage(phone[prev.shot]!, s) }
    drawImage(phone[cur.shot]!, s, alpha: p)
    if let r0 = cur.hl {
        let a = win(v, cur.t + 0.25, cur.t + 2.6, 0.3, 0.7)
        let r = CGRect(x: s.minX + r0.minX * k, y: s.minY + r0.minY * k, width: r0.width * k, height: r0.height * k).insetBy(dx: -3, dy: -3)
        let path = CGPath(roundedRect: r, cornerWidth: 14 * L.phoneS, cornerHeight: 14 * L.phoneS, transform: nil)
        ctx.addPath(path); ctx.setFillColor(C(cur.color, 0.12 * a)); ctx.fillPath()
        ctx.addPath(path); ctx.setStrokeColor(C(cur.color, 0.9 * a)); ctx.setLineWidth(2.5); ctx.strokePath()
    }
    var lock = 0.0
    for (a, b) in lockWins { lock = max(lock, win(v, a, b, 0.4, 0.5)) }
    if lock > 0 {
        let u = L.phoneS
        ctx.setFillColor(C(0x05060B, 0.93 * lock)); ctx.fill(s)
        let y0 = s.minY + s.height * 0.36
        symbol("lock.fill", CGRect(x: s.midX - 22 * u, y: y0, width: 44 * u, height: 44 * u), 0xFFFFFF, alpha: lock * 0.9)
        text("Locked", NSFont.systemFont(ofSize: 26 * u, weight: .semibold), NC(0xFFFFFF), s.minX, y0 + 58 * u, s.width, alpha: lock, align: .center)
        let pulse = 0.6 + 0.4 * sin(v * 5)
        pill(CGRect(x: s.midX - 95 * u, y: y0 + 104 * u, width: 190 * u, height: 36 * u), fill: C(0xFF9F0A, 0.16 * lock), stroke: C(0xFF9F0A, 0.6 * lock))
        ctx.setFillColor(C(0xFF9F0A, lock * pulse)); ctx.fillEllipse(in: CGRect(x: s.midX - 76 * u, y: y0 + 117 * u, width: 10 * u, height: 10 * u))
        text("Mic armed", NSFont.systemFont(ofSize: 16 * u, weight: .semibold), NC(0xFFC069), s.midX - 58 * u, y0 + 112 * u, 150 * u, alpha: lock)
    }
    ctx.restoreGState()
    let iw = 126 * k * 3, ih = 37 * k * 3
    pill(CGRect(x: s.midX - iw / 2, y: s.minY + 11 * k * 3, width: iw, height: ih), fill: C(0x000000), stroke: nil)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

// MARK: - Mac window and AI-app chat (illustrations)

func windowFrame(_ r: CGRect, _ title: String, _ a: Double) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 50, color: C(0x000000, 0.65 * a))
    let p = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.addPath(p); ctx.setFillColor(C(0x15161D, 0.97 * a)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.setStrokeColor(C(0xFFFFFF, 0.12 * a)); ctx.setLineWidth(1.2); ctx.strokePath()
    for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        ctx.setFillColor(C(UInt32(c), a)); ctx.fillEllipse(in: CGRect(x: r.minX + 20 + Double(i) * 22, y: r.minY + 17, width: 13, height: 13))
    }
    text(title, NSFont.systemFont(ofSize: 15, weight: .semibold), NC(0xA7ADC6), r.minX, r.minY + 13, r.width, alpha: a, align: .center)
    ctx.setFillColor(C(0xFFFFFF, 0.07 * a)); ctx.fill(CGRect(x: r.minX, y: r.minY + 46, width: r.width, height: 1))
}

func drawMac(_ v: Double, _ L: Layout) {
    guard L.mac > 0.001 else { return }
    let a = L.mac
    let r = macRect.offsetBy(dx: (1 - a) * 40, dy: 0)
    let code = v < VM(26) - 0.4
    let swap = code ? 1.0 : ramp(v, VM(26) - 0.4, VM(26) + 0.3)
    if code {
        windowFrame(r, "Terminal  ·  claude  ·  ~/login-service", a)
        var y = r.minY + 66
        for (t, line, col) in codeLines where v >= t {
            let la = a * ramp(v, t, t + 0.3)
            text(line, fMono, NC(col), r.minX + 26, y, r.width - 50, alpha: la)
            y += 34
        }
        if Int(v * 2) % 2 == 0 { ctx.setFillColor(C(0xFFFFFF, 0.7 * a)); ctx.fill(CGRect(x: r.minX + 26, y: y + 2, width: 10, height: 20)) }
    } else {
        let wa = a * swap
        windowFrame(r, "New Message", wa)
        text("To:", NSFont.systemFont(ofSize: 18), NC(0x8A90AA), r.minX + 26, r.minY + 64, 60, alpha: wa)
        pill(CGRect(x: r.minX + 64, y: r.minY + 62, width: 66, height: 28), fill: C(0x2F6FDB, 0.9 * wa), stroke: nil)
        text("Sam", NSFont.systemFont(ofSize: 16, weight: .semibold), NC(0xFFFFFF), r.minX + 64, r.minY + 66, 66, alpha: wa, align: .center)
        ctx.setFillColor(C(0xFFFFFF, 0.07 * wa)); ctx.fill(CGRect(x: r.minX + 20, y: r.minY + 104, width: r.width - 40, height: 1))
        let n = Int(Double(typed.count) * clamp((v - typeStart) / typeDur))
        let shown = String(typed.prefix(n))
        let f = NSFont.systemFont(ofSize: 24)
        let h = text(shown, f, NC(0xF1EFE8), r.minX + 26, r.minY + 126, r.width - 52, alpha: wa, lineSpacing: 4)
        // cursor after the last character (approximate by measuring the last line)
        let lastLine = shown.isEmpty ? "" : String(shown.split(separator: "\n").last ?? "")
        let lw = NSAttributedString(string: lastLine, attributes: [.font: f]).size().width
        let lines = max(1, Int((h + 4) / 33))
        var cx = r.minX + 26 + lw, cy = r.minY + 126 + Double(lines - 1) * 33
        if shown.isEmpty { cx = r.minX + 26; cy = r.minY + 126 }
        if lw > r.width - 60 { cx = r.minX + 26 + lw.truncatingRemainder(dividingBy: r.width - 52) }
        if Int(v * 2.2) % 2 == 0 || (v > typeStart && v < typeStart + typeDur) {
            ctx.setFillColor(C(MAC, wa)); ctx.fill(CGRect(x: cx + 2, y: cy + 3, width: 2.5, height: 28))
        }
        if v > typeStart + typeDur + 0.3 {
            let ta = wa * ramp(v, typeStart + typeDur + 0.3, typeStart + typeDur + 0.8)
            pill(CGRect(x: r.maxX - 250, y: r.maxY - 52, width: 226, height: 32), fill: C(MAC, 0.14 * ta), stroke: C(MAC, 0.6 * ta))
            text("Typed from your watch", NSFont.systemFont(ofSize: 15, weight: .semibold), NC(MAC), r.maxX - 250, r.maxY - 45, 226, alpha: ta, align: .center)
        }
    }
}

func bubble(_ r: CGRect, _ fill: UInt32, _ fa: Double, _ a: Double) {
    let p = CGPath(roundedRect: r, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.addPath(p); ctx.setFillColor(C(fill, fa * a)); ctx.fillPath()
}
func toolChip(_ x: Double, _ y: Double, _ label: String, _ a: Double, done: Bool) {
    let w = Double(label.count) * 9.2 + 64
    pill(CGRect(x: x, y: y, width: w, height: 34), fill: C(0xE07BFF, 0.10 * a), stroke: C(0xE07BFF, 0.5 * a))
    symbol(done ? "checkmark.circle.fill" : "magnifyingglass", CGRect(x: x + 12, y: y + 8, width: 18, height: 18), 0xE9B3FF, alpha: a)
    text(label, NSFont.monospacedSystemFont(ofSize: 15, weight: .medium), NC(0xE9B3FF), x + 38, y + 8, w - 40, alpha: a)
}
func drawChat(_ v: Double, _ L: Layout) {
    guard L.chat > 0.001 else { return }
    let a = L.chat
    let r = chatRect.offsetBy(dx: 0, dy: (1 - a) * 30)
    windowFrame(r, "Your AI app  ·  connected to AgentFlow", a)
    let x0 = r.minX + 28, w = r.width - 56
    let t0 = CHAT + 0.9
    let fq = NSFont.systemFont(ofSize: 21, weight: .medium), fa = NSFont.systemFont(ofSize: 20)
    var y = r.minY + 72
    func user(_ s: String, _ t: Double) {
        guard v >= t else { return }
        let ua = a * ramp(v, t, t + 0.35)
        let m = NSAttributedString(string: s, attributes: [.font: fq, .kern: 0])   // as text() draws it
        let tw = min(w * 0.8, ceil(m.size().width) + 52)
        let hh = ceil(m.boundingRect(with: NSSize(width: tw - 40, height: 500), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        bubble(CGRect(x: x0 + w - tw, y: y, width: tw, height: hh + 28), 0x3A3F5A, 1, ua)
        text(s, fq, NC(0xFFFFFF), x0 + w - tw + 20, y + 13, tw - 40, alpha: ua)
        y += hh + 46
    }
    func reply(_ s: String, _ t: Double, _ dur: Double) {
        guard v >= t else { return }
        let n = Int(Double(s.count) * clamp((v - t) / dur))
        let h = text(String(s.prefix(n)), fa, NC(0xE4E6F2), x0, y, w, alpha: a, lineSpacing: 6)
        y += max(h, 26) + 24
    }
    func tool(_ label: String, _ t: Double, _ doneAt: Double) {
        guard v >= t else { return }
        toolChip(x0, y, label, a * ramp(v, t, t + 0.3), done: v >= doneAt)
        y += 54
    }
    user("What did I capture today?", t0)
    tool("agentflow · search_thoughts", t0 + 0.8, t0 + 1.6)
    reply("Today you captured four things:\n•  Offsite idea: sunrise trail run, then breakfast at the lake (saved to Notion)\n•  After tempo runs: carbs plus protein within an hour\n•  Login test fixed by Claude Code, 148 tests passing\n•  You told Sam you'd be ten minutes late", t0 + 1.7, 2.6)
    user("Remind me to buy batteries for the headlamp.", CHAT + 7.4)
    tool("agentflow · add_thought", CHAT + 8.2, CHAT + 9.0)
    reply("Saved to your AgentFlow Thoughts.", CHAT + 9.1, 0.8)
}

// MARK: - Beams, nodes, speech

func bez(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
    let u = 1 - t
    return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
}
let cloud = CGPoint(x: 1236, y: 86)
func destPoint(_ v: Double, _ L: Layout) -> CGPoint {
    sceneIndex(v) >= 2 ? CGPoint(x: macRect.minX + 6, y: macRect.minY + 120) : CGPoint(x: 1700, y: 86)
}
func drawBeams(_ v: Double, _ L: Layout) {
    guard v < CHAT else { return }
    let wA = inWatch(L, CGPoint(x: 545, y: 250))
    let sr = phoneScreenRect(L)
    let pA = CGPoint(x: sr.minX - 4, y: sr.minY + 120 * L.phoneS)
    let pTop = CGPoint(x: sr.midX - 40 * L.phoneS, y: sr.minY - 16)
    let k = sceneIndex(v), sc = scenes[k]
    // transcription node
    var cloudA = 0.0
    for (t, b) in beams where b == .p2c || b == .c2p { cloudA = max(cloudA, win(v, t - 0.35, t + 1.25, 0.3, 0.4)) }
    if cloudA > 0 {
        glow(cloud, 80, 0x7FA8FF, 0.25 * cloudA)
        symbol("waveform", CGRect(x: cloud.x - 32, y: cloud.y - 24, width: 64, height: 48), 0xDCE6FF, alpha: cloudA * 0.95)
        text("speech → text", fTiny, NC(0xAFC2EE), cloud.x - 120, cloud.y + 30, 240, alpha: cloudA, align: .center)
    }
    // destination node (Notion page / Claude); the Mac window is its own destination
    if k < 2 {
        var da = 0.0
        for (t, b) in beams where b == .p2d || b == .d2p { da = max(da, win(v, t - 0.3, t + 1.6, 0.3, 0.5)) }
        if da > 0 {
            let d = destPoint(v, L)
            glow(d, 90, sc.color, 0.28 * da)
            symbol(sc.icon, CGRect(x: d.x - 26, y: d.y - 24, width: 52, height: 48), sc.color, alpha: da)
            text(sc.dest, NSFont.systemFont(ofSize: 16, weight: .semibold), NC(sc.color), d.x - 120, d.y + 30, 240, alpha: da, align: .center)
        }
    }
    for (t, b) in beams where v >= t - 0.05 && v < t + BEAM_DUR + 0.35 {
        var a: CGPoint, e: CGPoint, hex: UInt32 = 0x7FD1FF
        switch b {
        case .w2p: a = wA; e = pA
        case .p2w: a = pA; e = wA; hex = 0x9DF5C8
        case .p2c: a = pTop; e = cloud
        case .c2p: a = cloud; e = pTop; hex = 0x9DF5C8
        case .p2d: a = k >= 2 ? CGPoint(x: sr.midX, y: sr.minY - 12) : pTop; e = destPoint(v, L); hex = sc.color
        case .d2p: a = destPoint(v, L); e = k >= 2 ? CGPoint(x: sr.midX, y: sr.minY - 12) : pTop; hex = sc.color
        }
        let c = CGPoint(x: (a.x + e.x) / 2, y: min(a.y, e.y) - 100)
        let prog = clamp((v - t) / BEAM_DUR)
        let fade = 1 - ramp(v, t + BEAM_DUR, t + BEAM_DUR + 0.35)
        ctx.setStrokeColor(C(hex, 0.22 * fade)); ctx.setLineWidth(2); ctx.setLineDash(phase: 0, lengths: [4, 7])
        ctx.move(to: a); ctx.addQuadCurve(to: e, control: c); ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        for i in 0..<14 {
            let tt = prog - Double(i) * 0.022
            if tt < 0 { break }
            let q = bez(a, c, e, tt), rr = 7.0 - Double(i) * 0.4
            ctx.setFillColor(C(hex, (1 - Double(i) / 14) * fade))
            ctx.fillEllipse(in: CGRect(x: q.x - rr, y: q.y - rr, width: 2 * rr, height: 2 * rr))
        }
        glow(bez(a, c, e, prog), 34, hex, 0.6 * fade)
    }
}

// What was said, word by word while recording: the destination words in their colour.
func drawSpeech(_ v: Double) {
    for s in scenes {
        let t0 = VM(s.first + 1), t1 = VM(s.first + 2), end = VM(s.first + 4)
        let a = win(v, t0 - 0.1, end, 0.3, 0.5)
        guard a > 0 else { continue }
        let words = s.said.split(separator: " ").map(String.init)
        let n = Int(ceil(Double(words.count) * clamp((v - t0) / max(0.5, t1 - t0 - 0.3))))
        let x = 110.0, y = 760.0, w = 520.0
        let r = CGRect(x: x, y: y, width: w, height: 170)
        let p = CGPath(roundedRect: r, cornerWidth: 22, cornerHeight: 22, transform: nil)
        ctx.addPath(p); ctx.setFillColor(C(0xFFFFFF, 0.045 * a)); ctx.fillPath()
        ctx.addPath(p); ctx.setStrokeColor(C(s.color, 0.35 * a)); ctx.setLineWidth(1.4); ctx.strokePath()
        symbol("mic.fill", CGRect(x: x + 22, y: y + 22, width: 22, height: 22), s.color, alpha: a)
        text(v < t1 ? "YOU SAY" : "YOU SAID", NSFont.systemFont(ofSize: 13, weight: .bold), NC(s.color), x + 54, y + 25, 200, alpha: a, kern: 2)
        let shown = words.prefix(n).joined(separator: " ")
        let cmdLen = s.cmd.count
        let m = NSMutableAttributedString(string: "“" + shown + (n >= words.count ? "”" : ""), attributes: [
            .font: NSFont.systemFont(ofSize: 24, weight: .regular), .foregroundColor: NC(0xE4E6F2, a)])
        let hl = min(cmdLen, shown.count)
        if hl > 0 { m.addAttributes([.foregroundColor: NC(s.color, a), .font: NSFont.systemFont(ofSize: 24, weight: .bold)], range: NSRange(location: 1, length: hl)) }
        m.draw(with: NSRect(x: x + 22, y: y + 56, width: w - 44, height: 110), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

func drawCaptions(_ v: Double) {
    let x = 110.0, w = 520.0
    for ch in chapters where v >= ch.a && v < ch.b {
        let a = win(v, ch.a, ch.b, 0.4, 0.3)
        ctx.setFillColor(C(ch.color, a)); ctx.fill(CGRect(x: x, y: 345, width: 34, height: 3))
        text(ch.kicker, fKicker, NC(ch.color), x + 48, 334, 480, alpha: a, kern: 2.5)
    }
    for c in captions where v >= c.a && v < c.b {
        let a = win(v, c.a, c.b, 0.35, 0.25)
        let dy = (1 - ramp(v, c.a, c.a + 0.5)) * 18
        let th = text(c.title, fTitle, NC(0xFFFFFF), x, 378 + dy, w, alpha: a, kern: -0.8)
        text(c.sub, fSub, NC(0xA7ADC6), x, 378 + dy + th + 14, w - 20, alpha: a, lineSpacing: 5)
    }
}

// MARK: - Intro, privacy, outro

func drawIntro(_ v: Double) {
    guard v < INTRO + 0.5 else { return }
    let words: [(String, UInt32)] = [("Notion,", NOTION), ("Claude,", CLAUDE), ("Claude Code,", CODE), ("Type on my Mac,", MAC)]
    for (i, (w, col)) in words.enumerated() {
        let t = 0.35 + Double(i) * 0.62
        let a = win(v, t, t + 0.62, 0.12, 0.18)
        guard a > 0 else { continue }
        let s = 1 + 0.04 * ramp(v, t, t + 0.62)
        glow(CGPoint(x: 960, y: 500), 380, col, 0.22 * a)
        ctx.saveGState()
        ctx.translateBy(x: 960, y: 500); ctx.scaleBy(x: CGFloat(s), y: CGFloat(s)); ctx.translateBy(x: -960, y: -500)
        text(w, NSFont.systemFont(ofSize: 120, weight: .heavy), NC(col), 0, 420, 1920, alpha: a, kern: -3, align: .center)
        ctx.restoreGState()
    }
    let t2 = 0.35 + 4 * 0.62 + 0.1
    let a = win(v, t2, INTRO - 0.6, 0.5, 0.4)
    if a > 0 {
        let dy = (1 - ramp(v, t2, t2 + 0.8)) * 16
        glow(CGPoint(x: 960, y: 470), 420, 0x6D5BFF, 0.22 * a)
        text("Say where. It goes there.", NSFont.systemFont(ofSize: 76, weight: .bold), NC(0xFFFFFF), 0, 400 + dy, 1920, alpha: a, kern: -2, align: .center)
        text("AgentFlow turns your Garmin into a voice remote for AI.", NSFont.systemFont(ofSize: 30), NC(0xB9BEDA), 0, 510 + dy, 1920,
             alpha: a * ramp(v, t2 + 0.4, t2 + 1.0), align: .center)
    }
}

func drawPrivacy(_ v: Double) {
    guard v > PRIV - 0.5 && v < OUTRO + 0.3 else { return }
    let cards: [(String, String, String)] = [
        ("hand.raised.fill", "Your OK for anything risky", "Claude Code asks on your wrist. Allow takes two presses; silence means no."),
        ("switch.2", "AI apps see only what you share", "Syncing is off until you turn it on. Turn it off and every copy is deleted."),
        ("waveform.slash", "Recordings don't stay", "Audio is deleted once it's transcribed. Your Thoughts live on your phone."),
        ("person.crop.circle.badge.checkmark", "Your own Claude", "Your own Claude account on your Mac, or your own API key. Each device's access can be revoked."),
    ]
    for (i, c) in cards.enumerated() {
        let t0 = PRIV + 0.4 + Double(i) * 0.35
        let a = win(v, t0, OUTRO, 0.5, 0.4)
        guard a > 0 else { continue }
        let col = i % 2, row = i / 2
        let r = CGRect(x: 760 + Double(col) * 540, y: 290 + Double(row) * 260 + (1 - ramp(v, t0, t0 + 0.6)) * 24, width: 500, height: 220)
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
    glow(CGPoint(x: 960, y: 430), 480, 0x6D5BFF, 0.25 * a)
    text("AgentFlow", NSFont.systemFont(ofSize: 112, weight: .heavy), NC(0xFFFFFF), 0, 300, 1920, alpha: a, kern: -3, align: .center)
    text("Say where. It goes there.", NSFont.systemFont(ofSize: 38, weight: .medium), NC(0xD6D3FF), 0, 448, 1920,
         alpha: a * ramp(v, OUTRO + 0.5, OUTRO + 1.4), align: .center)
    let chips: [(String, UInt32)] = [("Thoughts", 0xE4E6F2), ("Claude", CLAUDE), ("Claude Code", CODE), ("Your Mac", MAC),
                                     ("Notion", NOTION), ("Webhooks", 0xFFC069), ("Any MCP app", 0xE07BFF)]
    let f = NSFont.systemFont(ofSize: 20, weight: .semibold)
    let widths = chips.map { NSAttributedString(string: $0.0, attributes: [.font: f]).size().width + 44 }
    var x = 960 - (widths.reduce(0, +) + Double(chips.count - 1) * 14) / 2
    for (i, (name, col)) in chips.enumerated() {
        let t = OUTRO + 1.2 + Double(i) * 0.12
        let ca = a * ramp(v, t, t + 0.4)
        pill(CGRect(x: x, y: 540 + (1 - ramp(v, t, t + 0.4)) * 12, width: widths[i], height: 44), fill: C(col, 0.10 * ca), stroke: C(col, 0.55 * ca))
        text(name, f, NC(col), x, 550 + (1 - ramp(v, t, t + 0.4)) * 12, widths[i], alpha: ca, align: .center)
        x += widths[i] + 14
    }
    text("Works today with a Forerunner 265 and an iPhone.", NSFont.systemFont(ofSize: 24), NC(0xA7ADC6),
         0, 640, 1920, alpha: a * ramp(v, OUTRO + 2.2, OUTRO + 3.0), align: .center)
    text("Watch and phone screens are the real apps in the Garmin Connect IQ and iOS simulators, with sample data. The Mac and AI-app windows are illustrations.",
         fTiny, NC(0x6B7190), 0, 1000, 1920, alpha: a * ramp(v, OUTRO + 2.4, OUTRO + 3.2), align: .center)
}

func render(_ v: Double) {
    drawBackground(v)
    let L = layout(v)
    drawBeams(v, L)
    drawMac(v, L)
    drawChat(v, L)
    drawWatch(v, L)
    drawPhone(v, L)
    drawCaptions(v)
    drawSpeech(v)
    drawIntro(v)
    drawPrivacy(v)
    drawOutro(v)
}

// MARK: - Soundtrack

func writeAudio() {
    let sr = 48000.0, n = Int(TOTAL * sr)
    var buf = [Float](repeating: 0, count: n)
    func midi(_ m: Double) -> Double { 440 * pow(2, (m - 69) / 12) }
    func add(_ start: Double, _ dur: Double, _ f: (Double) -> Double) {
        let a = Int(start * sr), b = min(n, Int((start + dur) * sr))
        guard a >= 0, a < b else { return }
        for i in a..<b { buf[i] += Float(f(Double(i - a) / sr)) }
    }
    // Pad: Dmaj9 · Bm9 · Gmaj9 · Asus, one bar each at 96 BPM.
    let bpm = 96.0, beat = 60 / bpm, bar = 4 * beat
    let chords: [[Double]] = [[50, 57, 66, 73, 76], [47, 54, 62, 69, 73], [43, 50, 59, 66, 69], [45, 52, 59, 62, 71]]
    for i in 0..<n {
        let t = Double(i) / sr
        let ci = Int(t / bar) % 4, nx = (ci + 1) % 4
        let x = (t.truncatingRemainder(dividingBy: bar)) / bar
        let mix = x > 0.85 ? ease((x - 0.85) / 0.15) : 0
        var s = 0.0
        for (k, m) in chords[ci].enumerated() {
            let f = midi(m), f2 = midi(chords[nx][k])
            let lfo = 0.85 + 0.15 * sin(2 * .pi * (0.11 + Double(k) * 0.03) * t + Double(k))
            s += ((1 - mix) * sin(2 * .pi * f * t) + mix * sin(2 * .pi * f2 * t)) * lfo * (k == 0 ? 0.9 : 0.5)
        }
        let env = ramp(t, 0, 2.0) * (1 - ramp(t, TOTAL - 3.5, TOTAL))
        buf[i] = Float(s * 0.035 * env)
    }
    // Pluck arpeggio in eighths and a soft kick on each beat, while the day plays.
    let grooveA = INTRO - 0.3, grooveB = OUTRO + 1.0
    var t = grooveA
    var step = 0
    while t < grooveB {
        let gain = ramp(t, grooveA, grooveA + 2) * (1 - ramp(t, grooveB - 2.5, grooveB))
        let ci = Int(t / bar) % 4
        let notes = chords[ci].dropFirst().map { $0 + 12 }
        let m = notes[[0, 2, 1, 3, 2, 1, 3, 2][step % 8]]
        add(t, 0.5) { x in (sin(2 * .pi * midi(m) * x) + 0.3 * sin(4 * .pi * midi(m) * x)) * exp(-x * 9) * 0.022 * gain }
        if step % 2 == 0 {
            add(t, 0.25) { x in sin(2 * .pi * (48 + 70 * exp(-x * 30)) * x) * exp(-x * 14) * 0.10 * gain }
        }
        if step % 4 == 2 {
            add(t, 0.06) { x in Double.random(in: -1...1) * exp(-x * 90) * 0.018 * gain }
        }
        t += beat / 2; step += 1
    }
    // Intro: a rising whoosh under the four destination words, and a soft hit on the tagline.
    for i in 0..<4 {
        let t0 = 0.35 + Double(i) * 0.62
        add(t0, 0.5) { x in Double.random(in: -1...1) * sin(.pi * x / 0.5) * 0.035 }
        add(t0, 0.7) { x in sin(2 * .pi * midi([74, 78, 81, 86][i]) * x) * exp(-x * 6) * 0.05 }
    }
    for (t, f) in [(0.35 + 4 * 0.62 + 0.1, 62.0), (OUTRO, 62.0)] {
        for m in [f, f + 7, f + 12, f + 16] { add(t, 2.2) { x in sin(2 * .pi * midi(m) * x) * exp(-x * 1.8) * 0.03 } }
    }
    for t in presses {
        add(t, 0.03) { x in (Double.random(in: -1...1) * 0.5 + sin(2 * .pi * 2400 * x)) * exp(-x * 220) * 0.12 }
    }
    for (t, p) in buzzes {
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
    for (t, b) in beams where b == .p2w {
        for (k, m) in [88.0, 95.0].enumerated() {
            add(t + BEAM_DUR + Double(k) * 0.09, 0.9) { x in sin(2 * .pi * midi(m) * x) * exp(-x * 5) * 0.04 }
        }
    }
    // Typing on the Mac, and the chat's tool calls.
    for i in 0..<typed.count where i % 1 == 0 {
        add(typeStart + typeDur * Double(i) / Double(typed.count), 0.02) { x in Double.random(in: -1...1) * exp(-x * 300) * 0.05 }
    }
    for t in [CHAT + 1.7, CHAT + 8.2 + 0.8] {
        for (k, m) in [83.0, 90.0, 95.0].enumerated() { add(t + Double(k) * 0.07, 0.8) { x in sin(2 * .pi * midi(m) * x) * exp(-x * 6) * 0.03 } }
    }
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
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/still-%05.1f.png", dir, t)))
    }
    FileHandle.standardError.write("stills written; TOTAL=\(TOTAL) CHAT=\(CHAT) PRIV=\(PRIV) OUTRO=\(OUTRO)\n".data(using: .utf8)!)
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
