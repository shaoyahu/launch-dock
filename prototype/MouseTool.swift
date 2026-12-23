import CoreGraphics
import Foundation

// Tiny real-pointer driver for the prototype harness.
// Coordinates are CoreGraphics global display points (origin at the top-left of the primary display).

let args = CommandLine.arguments

func usage() -> Never {
    fputs("usage: MouseTool move <x> <y> | MouseTool click <x> <y> | MouseTool drag <x1> <y1> <x2> <y2>\n", stderr)
    exit(2)
}

func currentCursor() -> CGPoint {
    CGEvent(source: nil)?.location ?? .zero
}

func postMouseEvent(_ type: CGEventType, at point: CGPoint, source: CGEventSource?) {
    guard let event = CGEvent(
        mouseEventSource: source,
        mouseType: type,
        mouseCursorPosition: point,
        mouseButton: .left
    ) else { return }
    event.post(tap: .cghidEventTap)
}

func warpCursor(to point: CGPoint) {
    CGWarpMouseCursorPosition(point)
    // Re-associate the hardware mouse with the cursor after warping.
    CGAssociateMouseAndMouseCursorPosition(boolean_t(1))
}

func move(to target: CGPoint, steps: Int) {
    let start = currentCursor()
    let source = CGEventSource(stateID: .hidSystemState)
    for step in 1...max(steps, 1) {
        let t = CGFloat(step) / CGFloat(max(steps, 1))
        let point = CGPoint(
            x: start.x + (target.x - start.x) * t,
            y: start.y + (target.y - start.y) * t
        )
        warpCursor(to: point)
        postMouseEvent(.mouseMoved, at: point, source: source)
        usleep(8_000)
    }
    usleep(60_000)
    let actual = currentCursor()
    print("move target=\(target.x),\(target.y) actual=\(actual.x),\(actual.y)")
}

func click(at target: CGPoint) {
    let source = CGEventSource(stateID: .hidSystemState)
    warpCursor(to: target)
    postMouseEvent(.mouseMoved, at: target, source: source)
    usleep(90_000)
    postMouseEvent(.leftMouseDown, at: target, source: source)
    usleep(80_000)
    postMouseEvent(.leftMouseUp, at: target, source: source)
    usleep(60_000)
    let actual = currentCursor()
    print("click target=\(target.x),\(target.y) actual=\(actual.x),\(actual.y)")
}

func drag(from start: CGPoint, to end: CGPoint, steps: Int) {
    let source = CGEventSource(stateID: .hidSystemState)
    warpCursor(to: start)
    postMouseEvent(.mouseMoved, at: start, source: source)
    usleep(150_000)
    postMouseEvent(.leftMouseDown, at: start, source: source)
    usleep(150_000)
    let total = max(steps, 1)
    for step in 1...total {
        let t = CGFloat(step) / CGFloat(total)
        let point = CGPoint(
            x: start.x + (end.x - start.x) * t,
            y: start.y + (end.y - start.y) * t
        )
        warpCursor(to: point)
        postMouseEvent(.leftMouseDragged, at: point, source: source)
        // Give the drag session time to start after the first few pixels of movement.
        usleep(step == 3 ? 300_000 : 14_000)
    }
    usleep(450_000)
    let held = currentCursor()
    postMouseEvent(.leftMouseUp, at: end, source: source)
    usleep(150_000)
    let actual = currentCursor()
    print("drag from=\(start.x),\(start.y) to=\(end.x),\(end.y) held=\(held.x),\(held.y) actual=\(actual.x),\(actual.y)")
}

let command = args.count >= 2 ? args[1] : ""

if command == "drag" {
    guard args.count >= 6,
          let x1 = Double(args[2]),
          let y1 = Double(args[3]),
          let x2 = Double(args[4]),
          let y2 = Double(args[5]) else {
        usage()
    }
    drag(from: CGPoint(x: x1, y: y1), to: CGPoint(x: x2, y: y2), steps: 36)
} else {
    guard args.count >= 4,
          let x = Double(args[2]),
          let y = Double(args[3]) else {
        usage()
    }
    let point = CGPoint(x: x, y: y)
    switch command {
    case "move":
        move(to: point, steps: 24)
    case "click":
        click(at: point)
    default:
        usage()
    }
}
