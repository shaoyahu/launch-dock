import AppKit
import CoreGraphics

let arguments = CommandLine.arguments

func argValue(_ flag: String, default defaultValue: String) -> String {
    if let index = arguments.firstIndex(of: flag), index + 1 < arguments.count {
        return arguments[index + 1]
    }
    return defaultValue
}

final class ProtoLogger {
    private let path: String
    private let queue = DispatchQueue(label: "com.launchdock.fullscreen-test.logger")
    private let formatter: ISO8601DateFormatter

    init(path: String) {
        self.path = path
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = formatter
        let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
    }

    func log(_ event: String, _ fields: [String: Any] = [:]) {
        var payload: [String: Any] = [
            "ts": formatter.string(from: Date()),
            "event": event
        ]
        for (key, value) in fields {
            payload[key] = value
        }
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else {
            return
        }
        queue.sync {
            guard let handle = FileHandle(forWritingAtPath: self.path) else { return }
            handle.seekToEndOfFile()
            handle.write(Data((line + "\n").utf8))
            handle.closeFile()
        }
    }
}

func rectArray(_ rect: NSRect) -> [Double] {
    [
        Double(rect.origin.x),
        Double(rect.origin.y),
        Double(rect.width),
        Double(rect.height)
    ]
}

final class FullscreenTestAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let logger: ProtoLogger
    var window: NSWindow!
    var enteredFullscreen = false

    init(logger: ProtoLogger) {
        self.logger = logger
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "FullscreenTest"
        window.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1120, height: 720))
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor(srgbRed: 0.91, green: 0.36, blue: 0.10, alpha: 1.0).cgColor
        content.autoresizingMask = [.width, .height]
        window.contentView = content

        let title = NSTextField(labelWithString: "FULLSCREEN TEST APP")
        title.font = NSFont.systemFont(ofSize: 54, weight: .heavy)
        title.textColor = .white
        title.alignment = .center
        title.frame = NSRect(x: 0, y: (720 - 70) / 2 + 20, width: 1120, height: 70)
        title.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        content.addSubview(title)

        let subtitle = NSTextField(labelWithString: "原生全屏 Space · 用于验证 LaunchDock 贴边浮现")
        subtitle.font = NSFont.systemFont(ofSize: 20, weight: .medium)
        subtitle.textColor = NSColor(white: 1, alpha: 0.82)
        subtitle.alignment = .center
        subtitle.frame = NSRect(x: 0, y: 330, width: 1120, height: 30)
        subtitle.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        content.addSubview(subtitle)

        if let targetScreen = NSScreen.screens.first {
            let size = NSSize(width: 1120, height: 720)
            let origin = NSPoint(
                x: targetScreen.frame.midX - size.width / 2,
                y: targetScreen.frame.midY - size.height / 2
            )
            window.setFrame(NSRect(origin: origin, size: size), display: true)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        logger.log("helper_launch", [
            "role": "helper",
            "pid": Int(getpid()),
            "window_frame_appkit": rectArray(window.frame),
            "screen_frame_appkit": rectArray(window.screen?.frame ?? .zero),
            "frontmost": frontmostInfo()
        ])

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willEnterFullScreen(_:)), name: NSWindow.willEnterFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(didEnterFullScreen(_:)), name: NSWindow.didEnterFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(willExitFullScreen(_:)), name: NSWindow.willExitFullScreenNotification, object: window)
        center.addObserver(self, selector: #selector(didExitFullScreen(_:)), name: NSWindow.didExitFullScreenNotification, object: window)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            self.logger.log("helper_toggle_requested", [
                "frontmost": self.frontmostInfo(),
                "style_mask": self.window.styleMask.rawValue,
                "pid": Int(getpid())
            ])
            self.window.toggleFullScreen(nil)
        }

        // Retry once if the first toggle did not take effect.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            guard let self, !self.enteredFullscreen else { return }
            self.logger.log("helper_toggle_retry", [
                "style_mask": self.window.styleMask.rawValue
            ])
            self.window.toggleFullScreen(nil)
        }
    }

    @objc private func willEnterFullScreen(_ notification: Notification) {
        logger.log("helper_will_enter_fullscreen", [
            "role": "helper",
            "pid": Int(getpid()),
            "frontmost": frontmostInfo()
        ])
    }

    @objc private func didEnterFullScreen(_ notification: Notification) {
        enteredFullscreen = true
        let presentation = NSApp.currentSystemPresentationOptions
        logger.log("helper_entered_fullscreen", [
            "role": "helper",
            "pid": Int(getpid()),
            "window_frame_appkit": rectArray(window.frame),
            "screen_frame_appkit": rectArray((window.screen ?? NSScreen.main)?.frame ?? .zero),
            "frontmost": frontmostInfo(),
            "presentation_options_raw": String(presentation.rawValue),
            "presentation_fullscreen": presentation.contains(.fullScreen),
            "style_mask_raw": String(window.styleMask.rawValue),
            "style_mask_fullscreen": window.styleMask.contains(.fullScreen)
        ])
    }

    @objc private func willExitFullScreen(_ notification: Notification) {
        logger.log("helper_will_exit_fullscreen", [
            "role": "helper",
            "pid": Int(getpid())
        ])
    }

    @objc private func didExitFullScreen(_ notification: Notification) {
        logger.log("helper_did_exit_fullscreen", [
            "role": "helper",
            "pid": Int(getpid())
        ])
    }

    private func frontmostInfo() -> [String: Any] {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return ["name": "", "bundle_id": "", "pid": -1]
        }
        return [
            "name": app.localizedName ?? "",
            "bundle_id": app.bundleIdentifier ?? "",
            "pid": Int(app.processIdentifier)
        ]
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

let logPath = argValue("--log", default: "/tmp/launchdock_proto.log")
let logger = ProtoLogger(path: logPath)
let app = NSApplication.shared
let delegate = FullscreenTestAppDelegate(logger: logger)
app.delegate = delegate
app.run()
