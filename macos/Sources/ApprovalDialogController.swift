import AppKit
import Foundation

/// Native macOS confirmation dialogs for sensitive actions and first-run screen-share consent.
/// Default button is always Deny / Cancel for fail-safe human governance.
final class ApprovalDialogController {
    @MainActor
    func confirmSensitiveAction(command: ActionCommandDTO, activeApp: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Confirm AntiDive Action"
        let reason = command.reason?.isEmpty == false ? command.reason! : "Policy requires approval."
        alert.informativeText = """
        App: \(activeApp)
        Action: \(command.action)
        Target: \(command.target_id ?? "(coordinates/none)")
        Reason: \(reason)
        """
        // First button is Return/default; keep Deny as the safe default.
        alert.addButton(withTitle: "Deny")
        alert.addButton(withTitle: "Allow Once")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @MainActor
    func confirmScreenCaptureConsent() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Allow Screen Snapshots?"
        alert.informativeText = """
        AntiDive sends pruned accessibility metadata (excluding password fields) and downscaled \
        screenshots to your configured local brain IPC server (127.0.0.1). No raw screenshots are \
        stored in the cloud by default.
        """
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Allow Session")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
