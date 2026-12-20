import AppKit
import ApplicationServices
import Foundation

/// Extracts a bounded, pruned AXUIElement snapshot for the frontmost app.
/// Drops AXSecureTextField values (both role and subrole) immediately at the OS edge
/// before IPC serialization, with depth limiting and cycle protection.
final class AXExtractor {
    private let maxNodes: Int
    private let maxDepth: Int
    private let decorativeRoles: Set<String> = ["AXSplitter", "AXGrowArea", "AXRuler", "AXRulerMarker"]

    init(maxNodes: Int = 120, maxDepth: Int = 18) {
        self.maxNodes = max(1, maxNodes)
        self.maxDepth = max(1, maxDepth)
    }

    func hasAccessibilityPermission() -> Bool {
        AXIsProcessTrusted()
    }

    func captureFrontmostSnapshot(
        targetApp: NSRunningApplication? = nil,
        dryRun: Bool = true,
        goal: String? = nil,
        screenDiffPct: Double = 100.0,
        imagePath: String? = nil
    ) -> SnapshotDTO {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontmost = NSWorkspace.shared.frontmostApplication
        let app: NSRunningApplication?
        if let targetApp, !targetApp.isTerminated {
            app = targetApp
        } else if let frontmost, frontmost.processIdentifier != ownPID {
            app = frontmost
        } else {
            app = nil
        }
        let appName = app?.localizedName ?? "Unknown"
        let screen = NSScreen.main ?? NSScreen.screens.first
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screen?.frame.maxY ?? 900
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let scale = Double(screen?.backingScaleFactor ?? 1.0)
        let display = DisplayInfo(width: max(1, Int(frame.width)), height: max(1, Int(frame.height)), scale: scale)
        // Global top-left origin matching macOS AX / CGEvent coordinates.
        let visibleRect = CGRect(
            x: frame.minX,
            y: primaryMaxY - frame.maxY,
            width: frame.width,
            height: frame.height
        )

        var windowTitle = appName
        var collected: [AXNodeDTO] = []
        var seenByHash: [CFHashCode: [AXUIElement]] = [:]

        if let pid = app?.processIdentifier, hasAccessibilityPermission() {
            let appElement = AXUIElementCreateApplication(pid)
            let rootElement = copyElementAttribute(appElement, kAXFocusedWindowAttribute as CFString) ?? appElement
            if let title = copyStringAttribute(rootElement, kAXTitleAttribute as CFString), !title.isEmpty {
                windowTitle = AntiDiveConstants.truncateLabel(title)
            }
            collect(
                element: rootElement,
                visibleRect: visibleRect,
                depth: 0,
                seenByHash: &seenByHash,
                into: &collected,
                maxCollect: maxNodes * 3
            )
        }

        let pruned = prioritizeAndCap(collected)
        let clampedDiff = min(100.0, max(0.0, screenDiffPct.isFinite ? screenDiffPct : 100.0))

        return SnapshotDTO(
            request_id: UUID().uuidString,
            timestamp_ms: Int(Date().timeIntervalSince1970 * 1000),
            active_app: appName,
            window_title: windowTitle,
            display: display,
            screen_diff_pct: clampedDiff,
            image_path: imagePath,
            goal: goal,
            dry_run: dryRun,
            ax_tree: pruned
        )
    }

    private func prioritizeAndCap(_ nodes: [AXNodeDTO]) -> [AXNodeDTO] {
        let ranked = nodes.sorted { lhs, rhs in
            let lSecure = AntiDiveConstants.blockedRoles.contains(lhs.role) ? 8 : 0
            let rSecure = AntiDiveConstants.blockedRoles.contains(rhs.role) ? 8 : 0
            let lScore = lSecure + (lhs.focused ? 4 : 0) + (!(lhs.actions?.isEmpty ?? true) ? 2 : 0) + (lhs.enabled ? 1 : 0)
            let rScore = rSecure + (rhs.focused ? 4 : 0) + (!(rhs.actions?.isEmpty ?? true) ? 2 : 0) + (rhs.enabled ? 1 : 0)
            return lScore > rScore
        }
        return Array(ranked.prefix(maxNodes))
    }

    private func markVisited(_ element: AXUIElement, seenByHash: inout [CFHashCode: [AXUIElement]]) -> Bool {
        let hash = CFHash(element)
        if let bucket = seenByHash[hash], bucket.contains(where: { CFEqual($0, element) }) {
            return false
        }
        seenByHash[hash, default: []].append(element)
        return true
    }

    private func collect(
        element: AXUIElement,
        visibleRect: CGRect,
        depth: Int,
        seenByHash: inout [CFHashCode: [AXUIElement]],
        into nodes: inout [AXNodeDTO],
        maxCollect: Int
    ) {
        guard depth <= maxDepth, nodes.count < maxCollect else { return }
        guard markVisited(element, seenByHash: &seenByHash) else { return }

        let role = copyStringAttribute(element, kAXRoleAttribute as CFString) ?? "AXUnknown"
        let subrole = copyStringAttribute(element, kAXSubroleAttribute as CFString)
        let isSecure = AntiDiveConstants.blockedRoles.contains(role)
            || (subrole.map { AntiDiveConstants.secureSubroles.contains($0) } ?? false)
        // Normalize secure subroles to AXSecureTextField so downstream policy & executor always block them.
        let effectiveRole = isSecure ? "AXSecureTextField" : role

        if !decorativeRoles.contains(role),
           let bounds = copyBounds(element),
           isVisible(bounds: bounds, in: visibleRect) {
            let title = copyStringAttribute(element, kAXTitleAttribute as CFString)
                ?? copyStringAttribute(element, kAXDescriptionAttribute as CFString)
                ?? ""
            // Hard edge rule: never read kAXValueAttribute (or selected text) on secure fields.
            let rawValue: String? = isSecure
                ? nil
                : copyStringAttribute(element, kAXValueAttribute as CFString)
            let enabled = copyBoolAttribute(element, kAXEnabledAttribute as CFString) ?? true
            let focused = copyBoolAttribute(element, kAXFocusedAttribute as CFString) ?? false
            let actions = copyInteractiveActions(element)

            let hasMeaningfulContent = isSecure || !title.isEmpty || rawValue != nil || !actions.isEmpty || focused
            if hasMeaningfulContent {
                nodes.append(
                    AXNodeDTO(
                        id: "ax_\(nodes.count + 1)",
                        role: effectiveRole,
                        label: title,
                        value: rawValue,
                        bounds: bounds,
                        enabled: enabled,
                        focused: focused,
                        actions: actions.isEmpty ? nil : actions
                    )
                )
            }
        }

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return
        }
        for child in children {
            guard nodes.count < maxCollect else { break }
            collect(
                element: child,
                visibleRect: visibleRect,
                depth: depth + 1,
                seenByHash: &seenByHash,
                into: &nodes,
                maxCollect: maxCollect
            )
        }
    }

    private func isVisible(bounds: [Int], in visibleRect: CGRect) -> Bool {
        guard AntiDiveConstants.isValidBounds(bounds) else { return false }
        let elemRect = CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
        return elemRect.intersects(visibleRect)
    }

    private func copyInteractiveActions(_ element: AXUIElement) -> [String] {
        var namesRef: CFArray?
        guard AXUIElementCopyActionNames(element, &namesRef) == .success,
              let names = namesRef as? [String] else {
            return []
        }
        let keep: Set<String> = ["AXPress", "AXConfirm", "AXShowMenu", "AXIncrement", "AXDecrement", "AXPick"]
        return names.filter { keep.contains($0) }
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attr: CFString) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attr: CFString) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success else { return nil }
        return ref as? String
    }

    private func copyBoolAttribute(_ element: AXUIElement, _ attr: CFString) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &ref) == .success else { return nil }
        return ref as? Bool
    }

    private func copyBounds(_ element: AXUIElement) -> [Int]? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posValue = posRef,
              let sizeValue = sizeRef,
              CFGetTypeID(posValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite else {
            return nil
        }
        return [Int(point.x), Int(point.y), Int(size.width), Int(size.height)]
    }
}
