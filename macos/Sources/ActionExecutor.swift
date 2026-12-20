import AppKit
import CoreGraphics
import Foundation

enum ExecutionStatus: String {
    case ok
    case dryRun = "dry_run"
    case guideBlocked = "guide_blocked"
    case staleTarget = "stale_target"
    case aborted
    case blocked
    case confirmRequired = "confirm_required"
    case error
}

/// Executes approved commands via CGEvent while enforcing kill-switch, risk, and dry_run guards first.
/// Tags all posted CGEvents with `AntiDiveConstants.syntheticEventUserData` so the physical-mouse
/// kill switch never self-triggers on AntiDive's own synthetic actions.
final class ActionExecutor {
    private let overlay: OverlayWindowController
    private let killSwitch: KillSwitchMonitor
    private let scrollClampRange: ClosedRange<Int32> = -50...50

    init(overlay: OverlayWindowController, killSwitch: KillSwitchMonitor) {
        self.overlay = overlay
        self.killSwitch = killSwitch
    }

    func execute(
        _ command: ActionCommandDTO,
        display: DisplayInfo,
        axTree: [AXNodeDTO] = [],
        dryRunEnabled: Bool,
        guideModeEnabled: Bool = false,
        userApproved: Bool = false
    ) -> ExecutionStatus {
        if killSwitch.isAborted {
            return .aborted
        }

        if command.risk == .block {
            return .blocked
        }

        if (command.risk == .confirm || command.action == "request_confirmation") && !userApproved {
            return .confirmRequired
        }

        if command.action == "highlight_overlay" {
            guard let bounds = resolveBounds(command: command, axTree: axTree) else {
                return .error
            }
            let style = command.params["style"]?.stringValue ?? "box"
            let label = command.params["label"]?.stringValue ?? ""
            overlay.showHighlight(bounds: bounds, label: label, style: style)
            return .ok
        }

        if command.action == "ask_user" || command.action == "finish" || command.action == "request_confirmation" {
            return .ok
        }

        // Freefall protocol invariant: Guide mode never acts — client refuses every input action.
        if guideModeEnabled {
            if let bounds = resolveBounds(command: command, axTree: axTree) {
                overlay.showHighlight(bounds: bounds, label: "[GUIDE] \(command.action)", style: "arrow")
            }
            return .guideBlocked
        }

        // Freefall safety/gate.py invariant: typed newlines press Return mid-text and can send messages.
        if command.action == "type_text",
           let text = command.params["text"]?.stringValue,
           (text.contains("\n") || text.contains("\r")),
           !userApproved {
            return .confirmRequired
        }

        // Freefall elements.py invariant: refuse stale_target when a referenced element vanished.
        if let targetID = command.target_id,
           ["click", "double_click", "right_click", "type_text"].contains(command.action),
           !axTree.contains(where: { $0.id == targetID }) {
            return .staleTarget
        }

        // Strict top-level dry-run guard: NEVER construct or emit CGEvent when dry_run is active.
        if dryRunEnabled || command.dry_run {
            if let bounds = resolveBounds(command: command, axTree: axTree) {
                overlay.showHighlight(bounds: bounds, label: "[DRY RUN] \(command.action)", style: "box")
            }
            return .dryRun
        }

        switch command.action {
        case "click":
            guard let point = resolvePoint(command: command, display: display, axTree: axTree) else { return .error }
            guard !killSwitch.isAborted else { return .aborted }
            postMouseClick(at: point, button: .left, clickCount: 1)
            return .ok

        case "double_click":
            guard let point = resolvePoint(command: command, display: display, axTree: axTree) else { return .error }
            guard !killSwitch.isAborted else { return .aborted }
            postMouseClick(at: point, button: .left, clickCount: 2)
            return .ok

        case "right_click":
            guard let point = resolvePoint(command: command, display: display, axTree: axTree) else { return .error }
            guard !killSwitch.isAborted else { return .aborted }
            postMouseClick(at: point, button: .right, clickCount: 1)
            return .ok

        case "type_text":
            guard let text = command.params["text"]?.stringValue else { return .error }
            if let targetID = command.target_id,
               let node = axTree.first(where: { $0.id == targetID }),
               AntiDiveConstants.blockedRoles.contains(node.role) {
                return .blocked
            }
            // Also block typing if the currently focused element is a secure password field.
            if axTree.contains(where: { $0.focused && AntiDiveConstants.blockedRoles.contains($0.role) }) {
                return .blocked
            }
            return postUnicodeText(text) ? .ok : .aborted

        case "press_key":
            guard let keys = command.params["keys"]?.stringArrayValue, !keys.isEmpty else { return .error }
            guard !killSwitch.isAborted else { return .aborted }
            return postKeyCombo(keys) ? .ok : .error

        case "scroll":
            let rawDX = Int32(clamping: command.params["dx"]?.intValue ?? 0)
            let rawDY = Int32(clamping: command.params["dy"]?.intValue ?? 0)
            let dx = min(scrollClampRange.upperBound, max(scrollClampRange.lowerBound, rawDX))
            let dy = min(scrollClampRange.upperBound, max(scrollClampRange.lowerBound, rawDY))
            let anchor = resolveScrollAnchor(command: command, display: display)
            guard !killSwitch.isAborted else { return .aborted }
            if let anchor {
                postMouseMove(to: anchor)
            }
            postScroll(dx: dx, dy: dy)
            return .ok

        case "focus_app":
            guard let appName = command.params["app_name"]?.stringValue, !appName.isEmpty else { return .error }
            guard !killSwitch.isAborted else { return .aborted }
            return focusApp(named: appName) ? .ok : .error

        default:
            return .error
        }
    }

    /// Release common modifiers & mouse buttons on kill-switch abort so an interrupted shortcut
    /// or drag never leaves keys or buttons stuck down.
    func releaseAllInputs() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let modifierKeyCodes: [CGKeyCode] = [
            55, // Left Command
            54, // Right Command
            56, // Left Shift
            60, // Right Shift
            58, // Left Option
            61, // Right Option
            59, // Left Control
            62, // Right Control
        ]
        for keyCode in modifierKeyCodes {
            postTagged(CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false))
        }
        let currentPos = CGEvent(source: source)?.location ?? .zero
        postTagged(CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: currentPos, mouseButton: .left))
        postTagged(CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: currentPos, mouseButton: .right))
        postTagged(CGEvent(mouseEventSource: source, mouseType: .otherMouseUp, mouseCursorPosition: currentPos, mouseButton: .center))
    }

    private func postTagged(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: AntiDiveConstants.syntheticEventUserData)
        event.post(tap: .cghidEventTap)
    }

    private func resolveBounds(command: ActionCommandDTO, axTree: [AXNodeDTO]) -> [Int]? {
        if let bounds = command.params["bounds"]?.intArrayValue, AntiDiveConstants.isValidBounds(bounds) {
            return bounds
        }
        if let targetID = command.target_id,
           let node = axTree.first(where: { $0.id == targetID }),
           AntiDiveConstants.isValidBounds(node.bounds) {
            return node.bounds
        }
        return nil
    }

    private func resolvePoint(command: ActionCommandDTO, display: DisplayInfo, axTree: [AXNodeDTO]) -> CGPoint? {
        if let x = command.params["x"]?.intValue,
           let y = command.params["y"]?.intValue {
            return AntiDiveConstants.clampPoint(x: x, y: y, display: display)
        }
        if let bounds = resolveBounds(command: command, axTree: axTree) {
            let cx = bounds[0] + bounds[2] / 2
            let cy = bounds[1] + bounds[3] / 2
            return AntiDiveConstants.clampPoint(x: cx, y: cy, display: display)
        }
        return nil
    }

    private func resolveScrollAnchor(command: ActionCommandDTO, display: DisplayInfo) -> CGPoint? {
        guard let at = command.params["at"]?.intArrayValue, at.count == 2 else { return nil }
        return AntiDiveConstants.clampPoint(x: at[0], y: at[1], display: display)
    }

    private func postMouseMove(to point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        postTagged(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
    }

    private func postMouseClick(at point: CGPoint, button: CGMouseButton, clickCount: Int) {
        let source = CGEventSource(stateID: .hidSystemState)
        let downType: CGEventType = button == .left ? .leftMouseDown : .rightMouseDown
        let upType: CGEventType = button == .left ? .leftMouseUp : .rightMouseUp

        for clickIndex in 1...max(1, clickCount) {
            if killSwitch.isAborted { return }
            let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: point, mouseButton: button)
            let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: point, mouseButton: button)
            down?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            up?.setIntegerValueField(.mouseEventClickState, value: Int64(clickIndex))
            postTagged(down)
            postTagged(up)
        }
    }

    private func postUnicodeText(_ text: String) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        for char in text {
            if killSwitch.isAborted { return false }
            var units = Array(char.utf16)
            guard !units.isEmpty,
                  let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else {
                continue
            }
            units.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                down.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
                up.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: base)
            }
            postTagged(down)
            postTagged(up)
        }
        return true
    }

    private func postKeyCombo(_ keys: [String]) -> Bool {
        var flags: CGEventFlags = []
        var modifierCodes: [CGKeyCode] = []
        var keyCode: CGKeyCode?

        for raw in keys {
            let key = raw.lowercased()
            switch key {
            case "cmd", "command":
                flags.insert(.maskCommand)
                modifierCodes.append(55)
            case "shift":
                flags.insert(.maskShift)
                modifierCodes.append(56)
            case "opt", "option", "alt":
                flags.insert(.maskAlternate)
                modifierCodes.append(58)
            case "ctrl", "control":
                flags.insert(.maskControl)
                modifierCodes.append(59)
            default:
                guard let code = mapKeyCode(key) else { return false }
                keyCode = code
            }
        }

        guard let targetCode = keyCode,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: targetCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: targetCode, keyDown: false) else {
            return false
        }

        // Send explicit modifier key-down transitions, target key, then reverse modifier key-up.
        var activeFlags: CGEventFlags = []
        for modCode in modifierCodes {
            if let modFlag = modifierFlag(for: modCode) {
                activeFlags.insert(modFlag)
            }
            let modDown = CGEvent(keyboardEventSource: source, virtualKey: modCode, keyDown: true)
            modDown?.flags = activeFlags
            postTagged(modDown)
        }
        down.flags = flags
        up.flags = flags
        postTagged(down)
        postTagged(up)
        for modCode in modifierCodes.reversed() {
            if let modFlag = modifierFlag(for: modCode) {
                activeFlags.remove(modFlag)
            }
            let modUp = CGEvent(keyboardEventSource: source, virtualKey: modCode, keyDown: false)
            modUp?.flags = activeFlags
            postTagged(modUp)
        }
        return true
    }

    private func modifierFlag(for keyCode: CGKeyCode) -> CGEventFlags? {
        switch keyCode {
        case 55: return .maskCommand
        case 56: return .maskShift
        case 58: return .maskAlternate
        case 59: return .maskControl
        default: return nil
        }
    }

    private func postScroll(dx: Int32, dy: Int32) {
        let event = CGEvent(
            scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
            units: .line,
            wheelCount: 2,
            wheel1: dy,
            wheel2: dx,
            wheel3: 0
        )
        postTagged(event)
    }

    private func focusApp(named name: String) -> Bool {
        let lower = name.lowercased()
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            ($0.localizedName ?? "").lowercased() == lower
        }) else {
            return false
        }
        return app.activate(options: [])
    }

    private func mapKeyCode(_ key: String) -> CGKeyCode? {
        let table: [String: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
            "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
            "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
            "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
            ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50,
            "delete": 51, "backspace": 51, "esc": 53, "escape": 53,
            "left": 123, "right": 124, "down": 125, "up": 126,
        ]
        return table[key]
    }
}
