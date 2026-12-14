// Draws the Simple app icon: a green triangle above a red circle and a blue square, drawn big.
// Usage: swift script/draw_icon.swift <mac-out.png> <ios-out.png> [preview-out.png]
// mac: 1024 canvas, macOS rounded-square tile (824 pt) with a soft shadow, transparent outside.
// ios: 1024 opaque, full bleed (iOS applies its own mask; App Store icons must have no alpha).
import AppKit

let red = NSColor(srgbRed: 1.0, green: 0.231, blue: 0.188, alpha: 1)      // #FF3B30
let blue = NSColor(srgbRed: 0.0, green: 0.478, blue: 1.0, alpha: 1)       // #007AFF
let green = NSColor(srgbRed: 0.204, green: 0.780, blue: 0.349, alpha: 1)  // #34C759

func shade(_ c: NSColor, _ k: CGFloat) -> NSColor { c.blended(withFraction: k, of: .white) ?? c }

/// Draws the three shapes inside `box` (y grows up, AppKit coordinates).
func drawShapes(in box: CGRect, ctx: CGContext) {
    let s = box.width
    func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        // x, y measured from the top-left of the box in unit space
        CGRect(x: box.minX + x * s, y: box.maxY - (y + h) * s, width: w * s, height: h * s)
    }
    func fill(_ path: CGPath, _ c: NSColor) {
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let b = path.boundingBoxOfPath
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [shade(c, 0.12).cgColor, c.cgColor] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: b.midX, y: b.maxY), end: CGPoint(x: b.midX, y: b.minY), options: [])
        ctx.restoreGState()
    }
    // Circle, bottom left.
    fill(CGPath(ellipseIn: r(0.0, 0.53, 0.46, 0.46), transform: nil), red)
    // Square, bottom right.
    let sq = r(0.54, 0.53, 0.46, 0.46)
    fill(CGPath(roundedRect: sq, cornerWidth: sq.width * 0.16, cornerHeight: sq.width * 0.16, transform: nil), blue)
    // Triangle, top centre, with rounded corners (on top so the three never read as a face).
    let tri = r(0.19, 0.0, 0.62, 0.48)
    let cr = s * 0.045
    let p1 = CGPoint(x: tri.midX, y: tri.maxY), p2 = CGPoint(x: tri.maxX, y: tri.minY), p3 = CGPoint(x: tri.minX, y: tri.minY)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: (p3.x + p2.x) / 2, y: p3.y))
    path.addArc(tangent1End: p2, tangent2End: p1, radius: cr)
    path.addArc(tangent1End: p1, tangent2End: p3, radius: cr)
    path.addArc(tangent1End: p3, tangent2End: p2, radius: cr)
    path.closeSubpath()
    fill(path, green)
}

func render(size: Int, mac: Bool) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let full = CGRect(x: 0, y: 0, width: size, height: size)
    let k = CGFloat(size) / 1024
    let bgTop = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), bgBottom = NSColor(srgbRed: 0.937, green: 0.937, blue: 0.957, alpha: 1)
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [bgTop.cgColor, bgBottom.cgColor] as CFArray, locations: [0, 1])!
    if mac {
        ctx.clear(full)
        let tile = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
        let tilePath = CGPath(roundedRect: tile, cornerWidth: 185 * k, cornerHeight: 185 * k, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 28 * k, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.addPath(tilePath); ctx.setFillColor(bgBottom.cgColor); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState(); ctx.addPath(tilePath); ctx.clip()
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
        ctx.restoreGState()
        drawShapes(in: tile.insetBy(dx: 824 * k * 0.085, dy: 824 * k * 0.085), ctx: ctx)
    } else {
        ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: full.maxY), end: CGPoint(x: 0, y: 0), options: [])
        drawShapes(in: full.insetBy(dx: 1024 * k * 0.10, dy: 1024 * k * 0.10), ctx: ctx)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func save(_ rep: NSBitmapImageRep, _ path: String, opaque: Bool) {
    var out = rep
    if opaque {
        // Re-render into an RGB image without alpha.
        let ci = CIImage(bitmapImageRep: rep)!
        let ctx = CIContext()
        let cg = ctx.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!
        let noAlpha = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        noAlpha.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        out = NSBitmapImageRep(cgImage: noAlpha.makeImage()!)
    }
    try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: swift draw_icon.swift <mac.png> <ios.png> [preview.png]"); exit(2) }
save(render(size: 1024, mac: true), args[1], opaque: false)
save(render(size: 1024, mac: false), args[2], opaque: true)
if args.count >= 4 { save(render(size: 1024, mac: true), args[3], opaque: false) }
print("ok")
