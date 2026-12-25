import AppKit
import SwiftUI

/// A hovered strip item's name and its frame inside the strip's SwiftUI coordinate space
/// (top-left origin, points). DockInstance converts the anchor to screen coordinates.
struct StripHoverInfo: Equatable {
    let name: String
    let anchor: CGRect
}

/// Collects each strip cell's frame in the strip coordinate space so the hover bubble can be
/// anchored to the icon even while the strip scrolls.
struct StripCellFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Hover state for the strip. Kept outside SwiftUI state to avoid re-rendering the strip on
/// every pointer move; only transitions of the visible bubble are forwarded to DockInstance.
final class StripHoverModel: ObservableObject {
    static let coordinateSpace = "LaunchDockStripContent"

    var onChange: ((StripHoverInfo?) -> Void)?
    private var frames: [String: CGRect] = [:]
    private var hoveredKey: String?
    private var dueKey: String?
    private var pendingShow: DispatchWorkItem?
    private var shown: StripHoverInfo?
    /// Short dwell delay so sweeping the pointer across the strip doesn't flash labels.
    var showDelay: TimeInterval = 0.16

    func updateFrames(_ newFrames: [String: CGRect]) {
        guard newFrames != frames else { return }
        frames = newFrames
        guard let key = hoveredKey, dueKey == key else { return }
        publish(key: key)
    }

    func enter(key: String, name: String) {
        hoveredKey = key
        dueKey = nil
        pendingShow?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.hoveredKey == key else { return }
            self.pendingShow = nil
            self.dueKey = key
            self.publish(key: key, name: name)
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + showDelay, execute: work)
    }

    func exit(key: String) {
        guard hoveredKey == key else { return }
        hoveredKey = nil
        dueKey = nil
        pendingShow?.cancel()
        pendingShow = nil
        clearShown()
    }

    func reset() {
        hoveredKey = nil
        dueKey = nil
        pendingShow?.cancel()
        pendingShow = nil
        frames = [:]
        clearShown()
    }

    private func publish(key: String, name: String? = nil) {
        guard let frame = frames[key] else { return }
        let label = name ?? shown?.name
        guard let label else { return }
        let info = StripHoverInfo(name: label, anchor: frame)
        guard shown != info else { return }
        shown = info
        onChange?(info)
    }

    private func clearShown() {
        guard shown != nil else { return }
        shown = nil
        onChange?(nil)
    }
}

/// Small floating name bubble for strip icons. Mirrors the system Dock's hover label and lives
/// in its own non-activating panel so it is not clipped by the strip window and never
/// intercepts pointer events.
final class HoverLabelPanel: NSPanel {
    fileprivate static let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    fileprivate static let horizontalPadding: CGFloat = 8
    private static let verticalPadding: CGFloat = 5
    private static let maxWidth: CGFloat = 260

    private let bubble = NSView()
    private let textView = HoverLabelTextView()

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = .dockSurface(spansAllSpaces: false)
        // Set last: isFloatingPanel resets the window level to .floating.
        self.level = level

        bubble.wantsLayer = true
        bubble.layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.88).cgColor
        bubble.layer?.cornerRadius = 7
        bubble.layer?.cornerCurve = .continuous
        bubble.layer?.borderWidth = 1
        bubble.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.12).cgColor

        textView.frame = bubble.bounds
        textView.autoresizingMask = [.width, .height]
        bubble.addSubview(textView)
        contentView = bubble
    }

    /// Matches the strip's Space behavior: the bubble follows visible panels instead of
    /// following the desktop strip into a full-screen Space during a Space switch.
    func setSpansAllSpaces(_ spansAllSpaces: Bool) {
        let behavior = NSWindow.CollectionBehavior.dockSurface(spansAllSpaces: spansAllSpaces)
        if collectionBehavior != behavior {
            collectionBehavior = behavior
        }
    }

    static func size(for text: String) -> CGSize {
        let width = min(measuredWidth(text), maxWidth - 2 * horizontalPadding)
        let height = measuredHeight()
        return CGSize(width: width + 2 * horizontalPadding, height: height + 2 * verticalPadding)
    }

    static func measuredWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    static func measuredHeight() -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }

    func present(_ text: String, frame: CGRect) {
        textView.text = text
        setFrame(frame, display: true)
        textView.frame = bubble.bounds
        textView.needsDisplay = true
        if !isVisible {
            orderFrontRegardless()
        } else {
            displayIfNeeded()
        }
    }
}

/// Draws the bubble text itself so measurement and rendering share the same font metrics
/// (an `NSTextField` cell adds its own insets and truncates the two-character CJK names).
private final class HoverLabelTextView: NSView {
    var text: String = ""

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: HoverLabelPanel.font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]
        let height = HoverLabelPanel.measuredHeight()
        let rect = NSRect(
            x: HoverLabelPanel.horizontalPadding,
            y: (bounds.height - height) / 2,
            width: max(0, bounds.width - 2 * HoverLabelPanel.horizontalPadding),
            height: height
        )
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }
}
