import AppKit

/// Menu-bar glyph: a screen outline with the drawer slid out of its left edge, carrying a 3 x 3 grid of app tiles.
/// It is the composition of assets/icon/AppIcon.svg reduced to one colour, drawn as a template image so that AppKit
/// tints it for light, dark and selected menu bars.
///
/// Geometry sits on whole points: the screen outline, the drawer edge and the gaps between tiles are 1 pt and every
/// tile is 2 pt, so the glyph stays crisp at 1x and 2x. Proportions follow the app icon - the drawer spans 71% of
/// the screen width and the tiles sit centred in it with half-a-tile side margins.
enum MenuBarGlyph {
    static let size = NSSize(width: 18, height: 18)

    static func image() -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LaunchDock"
        return image
    }

    private static func draw() {
        NSColor.black.setFill()
        NSColor.black.setStroke()

        // Screen: a 16 x 16 pt rounded square whose ink runs from 1 pt to 17 pt.
        let screen = NSBezierPath(
            roundedRect: NSRect(x: 1.5, y: 1.5, width: 15, height: 15),
            xRadius: 3.5,
            yRadius: 3.5
        )
        screen.lineWidth = 1
        screen.stroke()

        // Drawer edge: the rounded right side of the drawer, from the top of the screen down to the bottom.
        let edge = NSBezierPath()
        edge.move(to: NSPoint(x: 10, y: 16.5))
        edge.appendArc(withCenter: NSPoint(x: 10, y: 14), radius: 2.5, startAngle: 90, endAngle: 0, clockwise: true)
        edge.line(to: NSPoint(x: 12.5, y: 4))
        edge.appendArc(withCenter: NSPoint(x: 10, y: 4), radius: 2.5, startAngle: 0, endAngle: -90, clockwise: true)
        edge.lineWidth = 1
        edge.lineCapStyle = .butt
        edge.stroke()

        // App tiles: 3 x 3 squares of 2 pt with 1 pt gaps, centred in the drawer.
        for row in 0..<3 {
            for column in 0..<3 {
                let tile = NSBezierPath(
                    roundedRect: NSRect(x: 3 + 3 * CGFloat(column), y: 5 + 3 * CGFloat(row), width: 2, height: 2),
                    xRadius: 0.5,
                    yRadius: 0.5
                )
                tile.fill()
            }
        }
    }
}
