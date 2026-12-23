import CoreGraphics
import Foundation

// Real keyboard event driver for the UI harness.
// Usage: KeyboardTool type <text> | KeyboardTool key <keycode>

let args = CommandLine.arguments
let source = CGEventSource(stateID: .hidSystemState)

func post(_ event: CGEvent) {
    event.post(tap: .cghidEventTap)
}

func typeText(_ text: String) {
    for scalar in text.unicodeScalars {
        let units = Array(String(scalar).utf16)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { continue }
            units.withUnsafeBufferPointer { buffer in
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress!)
            }
            post(event)
            usleep(20_000)
        }
    }
}

func pressKey(_ keyCode: CGKeyCode) {
    if let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true) { post(down) }
    usleep(35_000)
    if let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) { post(up) }
    usleep(35_000)
}

guard args.count >= 3 else {
    fputs("usage: KeyboardTool type <text> | KeyboardTool key <keycode>\n", stderr)
    exit(2)
}

switch args[1] {
case "type":
    typeText(args[2])
    print("typed \(args[2].count) characters")
case "key":
    guard let code = UInt16(args[2]) else { exit(2) }
    pressKey(CGKeyCode(code))
    print("key \(code)")
default:
    exit(2)
}
