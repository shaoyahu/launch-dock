import AppKit
import CoreGraphics
import Foundation

// Prints the primary screen's display UUID and frames as tab-separated values:
// uuid \t frame_appkit \t visible_frame_appkit \t name
guard let screen = NSScreen.screens.first else {
    fputs("no screens\n", stderr)
    exit(1)
}
guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
    fputs("no display id\n", stderr)
    exit(1)
}
let displayID = CGDirectDisplayID(number.uint32Value)
let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID).takeRetainedValue()
let uuid = CFUUIDCreateString(nil, cfUUID) as String
func rectString(_ rect: NSRect) -> String {
    "\(rect.origin.x),\(rect.origin.y),\(rect.width),\(rect.height)"
}
print("\(uuid)\t\(rectString(screen.frame))\t\(rectString(screen.visibleFrame))\t\(screen.localizedName)")
