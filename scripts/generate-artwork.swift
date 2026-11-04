import AppKit
import CoreGraphics

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a) }
func drawPNG(width: Int, height: Int, path: URL, draw: () -> Void) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using: .png, properties: [:])!.write(to: path)
}
func bulb(in rect: NSRect) {
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: rect.minX, yBy: rect.minY)
    transform.scaleX(by: rect.width / 1024, yBy: rect.height / 1024)
    transform.concat()
    let background = NSBezierPath(roundedRect: NSRect(x: 68, y: 68, width: 888, height: 888), xRadius: 204, yRadius: 204)
    NSGradient(starting: rgb(255, 211, 139), ending: rgb(208, 108, 43))!.draw(in: background, angle: -70)
    let shadow = NSShadow(); shadow.shadowColor = rgb(111, 57, 16, 0.16); shadow.shadowBlurRadius = 25; shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    let p = NSBezierPath()
    p.move(to: NSPoint(x: 435, y: 366))
    p.curve(to: NSPoint(x: 391, y: 448), controlPoint1: NSPoint(x: 434, y: 402), controlPoint2: NSPoint(x: 410, y: 420))
    p.curve(to: NSPoint(x: 350, y: 565), controlPoint1: NSPoint(x: 366, y: 482), controlPoint2: NSPoint(x: 350, y: 518))
    p.curve(to: NSPoint(x: 512, y: 726), controlPoint1: NSPoint(x: 350, y: 658), controlPoint2: NSPoint(x: 423, y: 726))
    p.curve(to: NSPoint(x: 674, y: 565), controlPoint1: NSPoint(x: 601, y: 726), controlPoint2: NSPoint(x: 674, y: 658))
    p.curve(to: NSPoint(x: 633, y: 448), controlPoint1: NSPoint(x: 674, y: 518), controlPoint2: NSPoint(x: 658, y: 482))
    p.curve(to: NSPoint(x: 589, y: 366), controlPoint1: NSPoint(x: 614, y: 420), controlPoint2: NSPoint(x: 590, y: 402))
    p.close()
    rgb(255, 251, 238).setFill(); p.fill()
    NSShadow().set()
    for y: CGFloat in [326, 286] {
        let line = NSBezierPath(roundedRect: NSRect(x: 443, y: y, width: 138, height: 18), xRadius: 9, yRadius: 9)
        rgb(255, 251, 238).setFill(); line.fill()
    }
    let foot = NSBezierPath(roundedRect: NSRect(x: 476, y: 242, width: 72, height: 18), xRadius: 9, yRadius: 9)
    foot.fill()
    NSGraphicsContext.restoreGraphicsState()
}
try drawPNG(width: 1024, height: 1024, path: root.appendingPathComponent("assets/Lightbar.png")) { bulb(in: NSRect(x: 0, y: 0, width: 1024, height: 1024)) }
try drawPNG(width: 1200, height: 630, path: root.appendingPathComponent("website/public/social.png")) {
    rgb(250, 249, 246).setFill(); NSRect(x: 0, y: 0, width: 1200, height: 630).fill()
    bulb(in: NSRect(x: 845, y: 180, width: 250, height: 250))
    let title = "A little light.\nRight at hand." as NSString
    title.draw(in: NSRect(x: 90, y: 215, width: 740, height: 235), withAttributes: [.font: NSFont.systemFont(ofSize: 76, weight: .regular), .foregroundColor: rgb(42, 39, 35)])
    ("Lightbar  /  WiZ lights in your Mac’s menu bar." as NSString).draw(at: NSPoint(x: 96, y: 125), withAttributes: [.font: NSFont.systemFont(ofSize: 24), .foregroundColor: rgb(113, 105, 95)])
}
