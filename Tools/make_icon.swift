import AppKit

func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let px = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let S = CGFloat(px)
let body = CGRect(x: 100, y: 100, width: S - 200, height: S - 200)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: c(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(c(0x0B1430)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let space = CGColorSpaceCreateDeviceRGB()
let bg = CGGradient(colorsSpace: space, colors: [c(0x1D2F78), c(0x0B1330)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: S / 2, y: body.maxY), end: CGPoint(x: S / 2, y: body.minY), options: [])

let vp = CGPoint(x: S / 2, y: S / 2 + 36)
let glow = CGGradient(colorsSpace: space, colors: [c(0x4FD1FF, 0.55), c(0x4FD1FF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: vp, startRadius: 0, endCenter: vp, endRadius: 330, options: [])

let n = 7
for i in 0..<n {
    let scale = pow(0.74, CGFloat(i))
    let w = body.width * 0.80 * scale
    let cx = S / 2 + (vp.x - S / 2) * (1 - scale)
    let cy = S / 2 + (vp.y - S / 2) * (1 - scale)
    let r = CGRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w)
    let p = CGPath(roundedRect: r, cornerWidth: w * 0.24, cornerHeight: w * 0.24, transform: nil)
    ctx.addPath(p)
    ctx.setStrokeColor(c(0x4FD1FF, 0.25 + 0.75 * scale))
    ctx.setLineWidth(6 + 22 * scale)
    ctx.strokePath()
}
let core = CGRect(x: vp.x - 34, y: vp.y - 34, width: 68, height: 68)
ctx.addPath(CGPath(roundedRect: core, cornerWidth: 18, cornerHeight: 18, transform: nil))
ctx.setFillColor(c(0xE8FAFF)); ctx.fillPath()

let gloss = CGGradient(colorsSpace: space, colors: [c(0xFFFFFF, 0.14), c(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: S / 2, y: body.maxY), end: CGPoint(x: S / 2, y: S / 2), options: [])
ctx.restoreGState()

ctx.addPath(bodyPath)
ctx.setStrokeColor(c(0xFFFFFF, 0.10)); ctx.setLineWidth(3); ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()
let out = CommandLine.arguments[1]
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
