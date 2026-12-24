import Foundation
import CoreGraphics

/// Screen placement for the hover name bubble shown over a strip icon (mirrors the system
/// Dock's label: above the icon for a bottom dock, below for a top dock, and beside the icon
/// for left/right docks). Coordinates are AppKit-style screen coordinates (origin bottom-left).
public enum HoverLabelPlacement {
    public static let gap: CGFloat = 6
    public static let screenInset: CGFloat = 8

    public static func frame(
        labelSize: CGSize,
        iconFrame: CGRect,
        screenFrame: CGRect,
        edge: Edge
    ) -> CGRect {
        let width = ceil(labelSize.width)
        let height = ceil(labelSize.height)
        var x: CGFloat
        var y: CGFloat

        switch edge {
        case .bottom:
            x = iconFrame.midX - width / 2
            y = iconFrame.maxY + gap
        case .top:
            x = iconFrame.midX - width / 2
            y = iconFrame.minY - gap - height
        case .left:
            x = iconFrame.maxX + gap
            y = iconFrame.midY - height / 2
        case .right:
            x = iconFrame.minX - gap - width
            y = iconFrame.midY - height / 2
        }

        // Keep the bubble on screen along the axis it can travel.
        switch edge {
        case .bottom, .top:
            let minX = screenFrame.minX + screenInset
            let maxX = screenFrame.maxX - screenInset - width
            x = min(max(x, minX), max(minX, maxX))
        case .left, .right:
            let minY = screenFrame.minY + screenInset
            let maxY = screenFrame.maxY - screenInset - height
            y = min(max(y, minY), max(minY, maxY))
        }

        return CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }
}
