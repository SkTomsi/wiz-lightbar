import AppKit
import CoreText

_ = NSApplication.shared

// Render the share card from the same icon, typeface and colors as the website.
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let fontURL = root.appendingPathComponent("assets/fonts/InstrumentSerif-Regular.ttf")
var fontError: Unmanaged<CFError>?
guard CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &fontError),
      let headlineFont = NSFont(name: "InstrumentSerif-Regular", size: 108),
      let icon = NSImage(contentsOf: root.appendingPathComponent("assets/Lightbar.png")) else {
    fatalError("Could not load the Lightbar artwork or Instrument Serif font")
}
let width = 1200, height = 630
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r/255, green: g/255, blue: b/255, alpha: a)
}
func text(_ string: String, at point: NSPoint, font: NSFont, color: NSColor) {
    (string as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
}
let ink = color(41,39,35), muted = color(114,109,101)
color(250,249,246).setFill()
NSRect(x:0,y:0,width:1200,height:630).fill()
text("Lightbar", at:NSPoint(x:82,y:535), font:.systemFont(ofSize:28,weight:.semibold), color:ink)
let paragraph = NSMutableParagraphStyle()
paragraph.lineSpacing = -3
("WiZ lights.\nOn your Mac." as NSString).draw(in:NSRect(x:80,y:218,width:710,height:253), withAttributes:[.font:headlineFont,.foregroundColor:ink,.paragraphStyle:paragraph])
text("WiZ control from your Mac’s menu bar.", at:NSPoint(x:84,y:164), font:.systemFont(ofSize:25), color:muted)
let glow = NSGradient(colors:[color(237,178,98,0.26),color(237,178,98,0.07),color(250,249,246,0)])!
glow.draw(in:NSBezierPath(ovalIn:NSRect(x:690,y:120,width:470,height:410)),relativeCenterPosition:.zero)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(116,78,34,0.13)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width:0,height:-14)
shadow.set()
icon.draw(in:NSRect(x:784,y:208,width:282,height:282))
NSGraphicsContext.restoreGraphicsState()
color(219,215,208).setStroke()
let line = NSBezierPath(); line.lineWidth = 1
line.move(to:NSPoint(x:84,y:112));line.line(to:NSPoint(x:1116,y:112));line.stroke()
text("lightbar.sktomsi.lol",at:NSPoint(x:84,y:59),font:.systemFont(ofSize:19),color:muted)
text("macOS 26+",at:NSPoint(x:1007,y:59),font:.systemFont(ofSize:18),color:muted)
NSGraphicsContext.restoreGraphicsState()
let output = root.appendingPathComponent("website/public/og-lightbar.png")
try bitmap.representation(using:.png,properties:[:])!.write(to:output)
print("Generated 1200×630 OG image: \(output.path)")
