// Regenerates the Auditor logos and icons. Run via bin/auditor-brand (macOS only).
// Mark: a white check inside a ring on a deep-teal-to-green gradient, matching the iPhone app icon.
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let dark = NSColor(red: 0.04, green: 0.20, blue: 0.22, alpha: 1)
let light = NSColor(red: 0.09, green: 0.62, blue: 0.56, alpha: 1)

/// Draws the mark into a size x size bitmap. `rounded` gives transparent corners (favicons);
/// otherwise the square is opaque and full-bleed, as iOS and maskable Android icons need.
func png(_ size: Int, rounded: Bool, tinted: Bool = false, to path: String) {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let bg = rounded ? NSBezierPath(roundedRect: rect, xRadius: s * 0.22, yRadius: s * 0.22) : NSBezierPath(rect: rect)
    // Tinted variant: iOS 18 recolors the icon by luminance, so white on black.
    if tinted { NSColor.black.setFill(); bg.fill() } else { NSGradient(starting: dark, ending: light)!.draw(in: bg, angle: 60) }
    NSColor.white.setStroke()
    let k = s / 1024
    let ring = NSBezierPath(ovalIn: NSRect(x: 232 * k, y: 232 * k, width: 560 * k, height: 560 * k))
    ring.lineWidth = max(56 * k, 1.4); ring.stroke()
    let tick = NSBezierPath()
    tick.move(to: NSPoint(x: 380 * k, y: 515 * k)); tick.line(to: NSPoint(x: 480 * k, y: 410 * k)); tick.line(to: NSPoint(x: 660 * k, y: 610 * k))
    tick.lineWidth = max(64 * k, 1.6); tick.lineCapStyle = .round; tick.lineJoinStyle = .round; tick.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(path))
}

for (size, path) in [(512, "public/logo-pwa.png"), (512, "public/logo-pwa-maskable.png"),
                     (512, "public/android-chrome-512x512.png"), (192, "public/android-chrome-192x192.png"),
                     (180, "public/apple-touch-icon.png"), (152, "public/mstile-150x150.png")] {
    png(size, rounded: false, to: path)
}
png(32, rounded: true, to: "public/favicon-32x32.png")
png(16, rounded: true, to: "public/favicon-16x16.png")
png(72, rounded: true, to: "app/assets/images/logo-color.png")

// Flutter mobile app icons (flutter_launcher_icons reads these).
png(1024, rounded: false, to: "mobile/assets/icon/app_icon.png")
png(1024, rounded: false, to: "mobile/assets/icon/app_icon_dark.png")
png(1024, rounded: false, tinted: true, to: "mobile/assets/icon/app_icon_tinted.png")

// favicon.ico holding a single 32px PNG (valid since Windows Vista; all browsers accept it).
let ico32 = try! Data(contentsOf: root.appendingPathComponent("public/favicon-32x32.png"))
var ico = Data([0, 0, 1, 0, 1, 0, 32, 32, 0, 0, 1, 0, 32, 0])
withUnsafeBytes(of: UInt32(ico32.count).littleEndian) { ico.append(contentsOf: $0) }
withUnsafeBytes(of: UInt32(22).littleEndian) { ico.append(contentsOf: $0) }
ico.append(ico32)
try! ico.write(to: root.appendingPathComponent("public/favicon.ico"))

// SVGs. The mark's geometry in a 100-unit box.
func mark(x: Double, y: Double, size: Double, id: String) -> String {
    let k = size / 100
    return """
    <defs><linearGradient id="\(id)" x1="0" y1="1" x2="1" y2="0"><stop offset="0" stop-color="#0A3338"/><stop offset="1" stop-color="#179E8F"/></linearGradient></defs>
    <rect x="\(x)" y="\(y)" width="\(size)" height="\(size)" rx="\(22 * k)" fill="url(#\(id))"/>
    <circle cx="\(x + 50 * k)" cy="\(y + 50 * k)" r="\(24.6 * k)" fill="none" stroke="#fff" stroke-width="\(5.5 * k)"/>
    <path d="M\(x + 37.1 * k) \(y + 49.7 * k)L\(x + 46.9 * k) \(y + 59.96 * k)L\(x + 64.5 * k) \(y + 40.4 * k)" fill="none" stroke="#fff" stroke-width="\(6.25 * k)" stroke-linecap="round" stroke-linejoin="round"/>
    """
}
let font = "font-family=\"-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif\" font-weight=\"700\""
// Stacked mark + name, same 160x145 box as the logo it replaces.
let stacked = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 160 145" fill="none">
\(mark(x: 37, y: 0, size: 86, id: "a"))
<text x="80" y="136" text-anchor="middle" font-size="40" \(font) fill="#13857A" textLength="152" lengthAdjust="spacingAndGlyphs">Auditor</text>
</svg>

"""
try! stacked.write(to: root.appendingPathComponent("app/assets/images/logomark.svg"), atomically: true, encoding: .utf8)
try! stacked.write(to: root.appendingPathComponent("public/logo-offline.svg"), atomically: true, encoding: .utf8)
let square = """
<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36" viewBox="0 0 100 100" fill="none">
\(mark(x: 0, y: 0, size: 100, id: "b"))
</svg>

"""
try! square.write(to: root.appendingPathComponent("app/assets/images/logomark-color.svg"), atomically: true, encoding: .utf8)
try! square.write(to: root.appendingPathComponent("mobile/assets/images/logomark.svg"), atomically: true, encoding: .utf8)
let pinned = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><circle cx="50" cy="50" r="40" fill="none" stroke="#000" stroke-width="9"/><path d="M29 49.5L45 66L73 34" fill="none" stroke="#000" stroke-width="10" stroke-linecap="round" stroke-linejoin="round"/></svg>

"""
try! pinned.write(to: root.appendingPathComponent("public/safari-pinned-tab.svg"), atomically: true, encoding: .utf8)
print("icons regenerated")
