// Draws assets/icon.icns. Run: scripts/icon.sh
import AppKit
let out = CommandLine.arguments[1]
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.addPath(tile); c.clip()
    let g = CGGradient(colorsSpace: nil, colors: [CGColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1), CGColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1)] as CFArray, locations: nil)!
    c.drawLinearGradient(g, start: .init(x: 0, y: 924), end: .init(x: 0, y: 100), options: [])
    let p = CGMutablePath()
    p.addLines(between: [.init(x: 232, y: 372), .init(x: 392, y: 508), .init(x: 520, y: 420), .init(x: 792, y: 684)])
    c.addPath(p); c.setLineWidth(64); c.setLineCap(.round); c.setLineJoin(.round)
    c.setStrokeColor(CGColor(red: 0.30, green: 0.84, blue: 0.45, alpha: 1)); c.strokePath()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
