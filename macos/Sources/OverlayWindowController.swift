import AppKit
import SwiftUI

enum OverlayStyle: String {
    case box
    case arrow
    case cursor
}

/// Transparent click-through overlay for teaching highlights (box, arrow, AI cursor)
/// and dry-run target previews across single or multiple displays.
final class OverlayWindowController {
    private var window: NSWindow?
    private var hideWorkItem: DispatchWorkItem?

    func showHighlight(bounds: [Int], label: String, style: String = "box", autoHideSeconds: TimeInterval? = nil) {
        guard AntiDiveConstants.isValidBounds(bounds) else { return }
        let overlayStyle = OverlayStyle(rawValue: style) ?? .box

        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()

            let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 900
            let targetCenter = NSPoint(
                x: CGFloat(bounds[0]) + CGFloat(bounds[2]) / 2.0,
                y: CGFloat(bounds[1]) + CGFloat(bounds[3]) / 2.0
            )
            let screen = self.screen(forTopLeftPoint: targetCenter, primaryMaxY: primaryMaxY) ?? NSScreen.main
            let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            let appKitX = CGFloat(bounds[0])
            let appKitY = primaryMaxY - CGFloat(bounds[1]) - CGFloat(bounds[3])
            var rect = NSRect(x: appKitX, y: appKitY, width: CGFloat(bounds[2]), height: CGFloat(bounds[3]))

            // Expand minimum frame for arrow/cursor labels so small controls never clip text.
            if overlayStyle != .box {
                let minW: CGFloat = label.isEmpty ? 40 : 140
                let minH: CGFloat = label.isEmpty ? 40 : 56
                rect.size.width = max(rect.size.width, minW)
                rect.size.height = max(rect.size.height, minH)
            }
            rect = rect.intersection(screenFrame)
            guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }

            let overlay = self.window ?? self.makeWindow()
            overlay.setFrame(rect, display: true)
            overlay.contentView = NSHostingView(rootView: OverlayContentView(label: label, style: overlayStyle))
            overlay.orderFrontRegardless()
            self.window = overlay

            if let autoHideSeconds, autoHideSeconds > 0 {
                let item = DispatchWorkItem { [weak self] in
                    self?.window?.orderOut(nil)
                }
                self.hideWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + autoHideSeconds, execute: item)
            }
        }
    }

    func hide() {
        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()
            self.window?.orderOut(nil)
        }
    }

    private func screen(forTopLeftPoint point: NSPoint, primaryMaxY: CGFloat) -> NSScreen? {
        let appKitPoint = NSPoint(x: point.x, y: primaryMaxY - point.y)
        return NSScreen.screens.first { $0.frame.contains(appKitPoint) }
    }

    private func makeWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.isReleasedWhenClosed = false
        win.level = .screenSaver
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return win
    }
}

private struct OverlayContentView: View {
    let label: String
    let style: OverlayStyle

    var body: some View {
        switch style {
        case .box:
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.accentColor, lineWidth: 2.5)
                    .background(Color.accentColor.opacity(0.12))
                if !label.isEmpty {
                    Text(label)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor)
                        .foregroundColor(.white)
                        .cornerRadius(4)
                        .padding(2)
                }
            }
        case .arrow:
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: "arrow.down.right.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                if !label.isEmpty {
                    Text(label)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor)
                        .foregroundColor(.white)
                        .cornerRadius(4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .cursor:
            HStack(spacing: 4) {
                Image(systemName: "cursorarrow.rays")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                if !label.isEmpty {
                    Text(label)
                        .font(.caption2.bold())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.8))
                        .foregroundColor(.white)
                        .cornerRadius(4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
