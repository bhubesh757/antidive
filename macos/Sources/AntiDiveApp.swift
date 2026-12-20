import SwiftUI

@main
struct AntiDiveApp: App {
    @StateObject private var session = SessionController()

    var body: some Scene {
        MenuBarExtra("AntiDive", systemImage: session.isRunning ? "eye.fill" : "eye.circle") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Status: \(session.statusMessage)")
                    .font(.caption)
                Text("Last: \(session.lastActionSummary)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Divider()
                TextField("Goal (text instruction)", text: $session.goalText)
                    .frame(width: 240)
                    .disabled(session.isRunning)
                Toggle("Dry-Run Mode (safe)", isOn: $session.dryRunEnabled)
                    .disabled(session.isRunning)
                Toggle("Guide Mode (teach only, never acts)", isOn: $session.guideModeEnabled)
                    .disabled(session.isRunning)
                Text("Kill switch: double-Esc or move mouse")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Divider()
                HStack {
                    if session.isRunning {
                        Button("Stop") {
                            session.stopSession()
                        }
                    } else {
                        Button("Start") {
                            session.startSession()
                        }
                    }
                    Button("Check Brain Health") {
                        session.checkBrainHealth()
                    }
                    Button("Hide Overlay") {
                        session.overlay.hide()
                    }
                }
                Divider()
                Text("Accessibility: \(session.axExtractor.hasAccessibilityPermission() ? "Granted" : "Missing")")
                    .font(.caption2)
                Text("Screen Recording: \(session.screenCapture.hasScreenRecordingPermission() ? "Granted" : "Missing")")
                    .font(.caption2)
                Text("Input Monitoring: \(session.killSwitch.hasInputMonitoringPermission() ? "Granted" : "Missing")")
                    .font(.caption2)
                Divider()
                Button("Quit AntiDive") {
                    session.stopSession()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
            .padding(8)
        }
        .menuBarExtraStyle(.window)
    }
}
