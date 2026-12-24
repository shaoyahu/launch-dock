import AppKit
import Foundation

// Menu-bar glyph gate. Rasterises the production image (Sources/LaunchDockApp/MenuBarGlyph.swift) at 1x and 2x and
// asserts what the menu bar relies on: an 18 x 18 pt template with an accessibility label, a transparent
// background, and nine separate tiles inside the drawer.
//
// usage: menubar-glyph-check [<directory>]   (also writes glyph_1x.png and glyph_2x.png there)

let image = MenuBarGlyph.image()
var failures: [String] = []
var checks = 0

func expect(_ condition: Bool, _ what: String) {
    checks += 1
    if !condition { failures.append(what) }
}

expect(image.size == NSSize(width: 18, height: 18), "size is \(image.size), expected 18 x 18 pt")
expect(image.isTemplate, "image is not a template, so the menu bar would not tint it")
expect(
    image.accessibilityDescription == "LaunchDock",
    "accessibility description is \(image.accessibilityDescription ?? "nil"), expected \"LaunchDock\""
)

func raster(_ scale: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(image.size.width) * scale,
        pixelsHigh: Int(image.size.height) * scale,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// Alpha of the pixel under a glyph point (points, origin bottom-left). The glyph is vertically symmetric, so the
/// result does not depend on which way the bitmap rows run.
func alpha(_ rep: NSBitmapImageRep, _ scale: Int, _ point: NSPoint) -> CGFloat {
    let x = min(rep.pixelsWide - 1, max(0, Int(point.x * CGFloat(scale))))
    let y = min(rep.pixelsHigh - 1, max(0, Int((image.size.height - point.y) * CGFloat(scale))))
    return rep.colorAt(x: x, y: y)?.alphaComponent ?? -1
}

// Glyph coordinates in points: the tiles occupy 3..11 x 5..13, the drawer edge is ink at 12..13, and the screen
// outline is ink at 1..2 and 16..17.
let tileCentres = (0..<3).flatMap { row in
    (0..<3).map { column in NSPoint(x: 4 + 3 * CGFloat(column), y: 6 + 3 * CGFloat(row)) }
}
let clear: [(String, NSPoint)] = [
    ("gap between tile columns", NSPoint(x: 5.5, y: 9)),
    ("gap between tile columns", NSPoint(x: 8.5, y: 9)),
    ("gap between tile rows", NSPoint(x: 7, y: 7.5)),
    ("gap between tile rows", NSPoint(x: 7, y: 10.5)),
    ("drawer margin left of the tiles", NSPoint(x: 2.5, y: 9)),
    ("drawer margin right of the tiles", NSPoint(x: 11.5, y: 9)),
    ("drawer margin below the tiles", NSPoint(x: 7, y: 3.5)),
    ("drawer margin above the tiles", NSPoint(x: 7, y: 14.5)),
    ("screen area right of the drawer", NSPoint(x: 14.5, y: 9)),
    ("outside the rounded corner", NSPoint(x: 1.5, y: 1.5)),
    ("outside the rounded corner", NSPoint(x: 16.5, y: 1.5)),
    ("outside the rounded corner", NSPoint(x: 1.5, y: 16.5)),
    ("outside the rounded corner", NSPoint(x: 16.5, y: 16.5)),
]
let ink: [(String, NSPoint)] = [
    ("screen outline bottom", NSPoint(x: 9, y: 1.5)),
    ("screen outline top", NSPoint(x: 9, y: 16.5)),
    ("screen outline left", NSPoint(x: 1.5, y: 9)),
    ("screen outline right", NSPoint(x: 16.5, y: 9)),
    ("drawer edge", NSPoint(x: 12.5, y: 9)),
]

let previewDirectory = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : nil
if let previewDirectory {
    try? FileManager.default.createDirectory(atPath: previewDirectory, withIntermediateDirectories: true)
}

for scale in [1, 2] {
    let rep = raster(scale)
    // At 1x every pixel of a 2 pt tile is a corner quadrant, so the 0.5 pt corner radius leaves it about 93% covered.
    for point in tileCentres {
        let value = alpha(rep, scale, point)
        expect(value > 0.85, "\(scale)x: tile centre (\(point.x), \(point.y)) has alpha \(value), expected ink")
    }
    for (name, point) in clear {
        let value = alpha(rep, scale, point)
        expect(value < 0.01, "\(scale)x: \(name) (\(point.x), \(point.y)) has alpha \(value), expected transparent")
    }
    for (name, point) in ink {
        let value = alpha(rep, scale, point)
        expect(value > 0.99, "\(scale)x: \(name) (\(point.x), \(point.y)) has alpha \(value), expected ink")
    }

    // Nothing may touch the image edge: the menu bar centres the image and a clipped outline would look cut off.
    var edgeInk = 0
    var covered = 0.0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            let value = rep.colorAt(x: x, y: y)?.alphaComponent ?? 1
            covered += value
            if x == 0 || y == 0 || x == rep.pixelsWide - 1 || y == rep.pixelsHigh - 1, value > 0.01 { edgeInk += 1 }
        }
    }
    expect(edgeInk == 0, "\(scale)x: \(edgeInk) pixels on the image edge carry ink, expected a transparent border")
    let coverage = covered / CGFloat(rep.pixelsWide * rep.pixelsHigh)
    expect(coverage > 0.25 && coverage < 0.40, "\(scale)x: ink coverage is \(coverage), expected 0.25...0.40")

    if let previewDirectory {
        let url = URL(fileURLWithPath: previewDirectory, isDirectory: true).appendingPathComponent("glyph_\(scale)x.png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    print("\(scale)x: ink coverage \(String(format: "%.3f", coverage))")
}

if !failures.isEmpty {
    fputs("MENU-BAR GLYPH FAIL:\n", stderr)
    for failure in failures { fputs("  \(failure)\n", stderr) }
    exit(1)
}
print("menu-bar glyph gate passed: \(checks) checks at 1x and 2x")
