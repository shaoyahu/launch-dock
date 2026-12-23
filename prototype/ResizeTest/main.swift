import AppKit
import Foundation

// Disposable ordinary-window app for verifying LaunchDock's AX window avoidance.
// Registers as a regular app with a standard titled resizable NSWindow, logs its frame on
// every move/resize, and zooms to NSScreen.main.visibleFrame when a trigger file appears.

let arguments = CommandLine.arguments

func argValue(_ flag: String, default defaultValue: String) -> String {
    if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count {
        return arguments[index + 1]
    }
    return defaultValue
}

final class FrameLogger {
    private let path: String?
    private let queue = DispatchQueue(label: "com.launchdock.resizetest.logger")
    private let formatter: ISO8601DateFormatter

    init(path: String?) {
        self.path = path
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = formatter
        if let path {
            try? FileManager.default.createDirectory(
                at: URL(fileURLWithPath: path).deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil)
            }
        }
    }

    func log(_ event: String, _ fields: [String: Any] = [:]) {
        var payload: [String: Any] = ["ts": formatter.string(from: Date()), "event": event]
        for (key, value) in fields { payload[key] = value }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8),
              let path else { return }
        queue.sync {
            guard let handle = FileHandle(forWritingAtPath: path) else { return }
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            handle.closeFile()
        }
    }
}

func rectArray(_ rect: NSRect) -> [Double] {
    [Double(rect.origin.x), Double(rect.origin.y), Double(rect.width), Double(rect.height)]
}

final class ResizeTestAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let logger: FrameLogger
    let initialFrame: NSRect
    let zoomTriggerPath: String?
    var window: NSWindow!
    var zoomTimer: Timer?

    init(logger: FrameLogger, initialFrame: NSRect, zoomTriggerPath: String?) {
        self.logger = logger
        self.initialFrame = initialFrame
        self.zoomTriggerPath = zoomTriggerPath
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
        window = NSWindow(contentRect: initialFrame, styleMask: style, backing: .buffered, defer: false)
        window.title = "ResizeTest"
        window.delegate = self
        window.setFrame(initialFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        logger.log("helper_started", [
            "pid": Int(getpid()),
            "frame_appkit": rectArray(window.frame)
        ])
        if let zoomTriggerPath {
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                guard let self, FileManager.default.fileExists(atPath: zoomTriggerPath) else { return }
                try? FileManager.default.removeItem(atPath: zoomTriggerPath)
                self.zoom()
            }
            RunLoop.main.add(timer, forMode: .common)
            zoomTimer = timer
        }
    }

    private func zoom() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let target = screen.visibleFrame
        logger.log("zoom_requested", ["frame_appkit": rectArray(target)])
        window.setFrame(target, display: true)
        logger.log("zoom_applied", ["frame_appkit": rectArray(window.frame)])
    }

    func windowDidMove(_ notification: Notification) {
        logger.log("window_moved", ["frame_appkit": rectArray(window.frame)])
    }

    func windowDidResize(_ notification: Notification) {
        logger.log("window_resized", ["frame_appkit": rectArray(window.frame)])
    }

    func applicationWillTerminate(_ notification: Notification) {
        zoomTimer?.invalidate()
        logger.log("helper_terminated", ["frame_appkit": rectArray(window.frame)])
    }
}

let logPath = argValue("--log", default: "")
let frameArg = argValue("--frame", default: "650,350,500,350")
let frameValues = frameArg.split(separator: ",").compactMap { Double($0) }
let initialFrame = frameValues.count == 4
    ? NSRect(x: frameValues[0], y: frameValues[1], width: frameValues[2], height: frameValues[3])
    : NSRect(x: 650, y: 350, width: 500, height: 350)
let zoomTriggerPath = argValue("--zoom-trigger", default: "")

let app = NSApplication.shared
let delegate = ResizeTestAppDelegate(
    logger: FrameLogger(path: logPath.isEmpty ? nil : logPath),
    initialFrame: initialFrame,
    zoomTriggerPath: zoomTriggerPath.isEmpty ? nil : zoomTriggerPath
)
app.delegate = delegate
app.run()
