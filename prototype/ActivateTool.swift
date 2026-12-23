import AppKit
import Foundation

// Activate a running app by PID (used by the window-avoidance harness so the
// helper window is frontmost before real mouse drags are synthesized).
let args = CommandLine.arguments
guard args.count >= 2, let pid = Int32(args[1]) else {
    fputs("usage: ActivateTool <pid>\n", stderr)
    exit(2)
}
guard let app = NSRunningApplication(processIdentifier: pid) else {
    fputs("no running application for pid \(pid)\n", stderr)
    exit(1)
}
let ok = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
print("activate pid=\(pid) ok=\(ok)")
