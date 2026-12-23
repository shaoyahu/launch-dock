import AppKit
import ApplicationServices
import Foundation

// usage: AXPressTool <pid> <label>
// Performs AXPress on the first button whose title/description matches <label>.
let args = CommandLine.arguments
guard args.count >= 3, let pid = Int32(args[1]) else {
    fputs("usage: AXPressTool <pid> <label>\n", stderr)
    exit(2)
}
let label = args[2]
let app = AXUIElementCreateApplication(pid)
var visited = 0
var pressed = false

func attr(_ element: AXUIElement, _ name: CFString) -> String {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name, &ref) == .success else { return "" }
    return (ref as? String) ?? ""
}

func walk(_ element: AXUIElement, depth: Int) {
    guard !pressed, depth <= 16, visited < 5000 else { return }
    visited += 1
    let role = attr(element, kAXRoleAttribute as CFString)
    let title = attr(element, kAXTitleAttribute as CFString)
    let desc = attr(element, kAXDescriptionAttribute as CFString)
    if (role == "AXButton" || role == "AXCheckBox" || role == "AXRadioButton"),
       title == label || desc == label || desc.contains(label) || title.contains(label) {
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        print("press \(label) -> \(result.rawValue)")
        pressed = result == .success
        return
    }
    var childrenRef: CFTypeRef?
    if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
       let children = childrenRef as? [AXUIElement] {
        for child in children {
            walk(child, depth: depth + 1)
            if pressed { return }
        }
    }
}

walk(app, depth: 0)
if !pressed {
    fputs("button not found: \(label)\n", stderr)
    exit(1)
}
