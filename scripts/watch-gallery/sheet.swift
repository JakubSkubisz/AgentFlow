// Contact sheet for scripts/watch-gallery.sh: crops the watch face out of each simulator
// screenshot and tiles them, 6 per row, with the file name under each.
// Usage: swift sheet.swift <dir with *.png> <out.png>
import AppKit
let dir = CommandLine.arguments[1], out = CommandLine.arguments[2]
let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".png") }.sorted()
let tile = 360.0, label = 26.0, cols = 6
let rows = (files.count + cols - 1) / cols
let W = Double(cols) * tile, H = Double(rows) * (tile + label)
let img = NSImage(size: NSSize(width: W, height: H))
img.lockFocus()
NSColor(white: 0.15, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
for (i, f) in files.enumerated() {
    guard let src = NSImage(contentsOfFile: "\(dir)/\(f)"), let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
    let w = Double(cg.width), h = Double(cg.height)
    let r = 0.335 * w, cx = 0.513 * w, cy = 0.503 * h
    guard let crop = cg.cropping(to: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)) else { continue }
    let col = i % cols, row = i / cols
    let x = Double(col) * tile, y = H - Double(row + 1) * (tile + label) + label
    NSImage(cgImage: crop, size: .zero).draw(in: NSRect(x: x, y: y, width: tile, height: tile))
    (f as NSString).deletingPathExtension.draw(at: NSPoint(x: x + 8, y: y - label + 5),
        withAttributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 15)])
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
