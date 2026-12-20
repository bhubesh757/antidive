import AppKit
import SwiftUI

@main
struct AntiDiveApp: App {
    @StateObject private var session = SessionController()

    init() {
        // Ensure the app appears in the Dock and brings its main control window to the front.
        DispatchQueue.main.async {
            NSApp?.setActivationPolicy(.regular)
            NSApp?.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        Window("AntiDive", id: "main") {
            AntiDiveControlView(session: session)
                .frame(minWidth: 360, idealWidth: 400, minHeight: 320)
                .padding(16)
        }
        .windowResizability(.contentSize)

        MenuBarExtra("AntiDive", systemImage: session.isRunning ? "eye.fill" : "eye.circle") {
            Text("Status: \(session.statusMessage)")
            Text("Target: \(session.targetAppName)")
            Divider()
            Button("Show Control Window") {
                NSApp?.activate(ignoringOtherApps: true)
            }
            if session.isRunning {
                Button("Stop") { session.stopSession() }
            } else {
                Button("Start") { session.startSession() }
            }
            Button("Hide Overlay") { session.overlay.hide() }
            Divider()
            Button("Quit AntiDive") {
                session.shutdown()
                NSApplication.shared.terminate(nil)
            }
        }
    }
}

private struct AntiDiveControlView: View {
    @ObservedObject var session: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: session.isRunning ? "eye.fill" : "eye.circle")
                    .font(.title2)
                Text("AntiDive")
                    .font(.headline)
                Spacer()
                Text(session.dryRunEnabled ? "DRY RUN" : (session.guideModeEnabled ? "GUIDE" : "LIVE"))
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(session.dryRunEnabled ? Color.green.opacity(0.2) : Color.orange.opacity(0.25))
                    .cornerRadius(4)
            }
            Text("Status: \(session.statusMessage)")
                .font(.caption)
            Text("Target app: \(session.targetAppName)")
                .font(.caption2)
                .foregroundColor(.secondary)
            Text("Last: \(session.lastActionSummary)")
                .font(.caption2)
                .foregroundColor(.secondary)
            Divider()
            TextField("Goal (text instruction)", text: $session.goalText)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 260)
                .disabled(session.isRunning)
            Toggle("Dry-Run Mode (safe)", isOn: $session.dryRunEnabled)
                .disabled(session.isRunning)
            Toggle("Guide Mode (teach only, never acts)", isOn: $session.guideModeEnabled)
                .disabled(session.isRunning)
            Text("Kill switch: double-Esc or move mouse (>20 px)")
                .font(.caption2)
                .foregroundColor(.secondary)
            Divider()
            HStack {
                if session.isRunning {
                    Button("Stop") {
                        session.stopSession()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button("Start") {
                        session.startSession()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Check Brain Health") {
                    session.checkBrainHealth()
                }
                Button("Hide Overlay") {
                    session.overlay.hide()
                }
            }
            Divider()
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility: \(session.hasAccessibility ? "Granted" : "Missing")")
                    Text("Screen Recording: \(session.hasScreenRecording ? "Granted" : "Missing")")
                    Text("Input Monitoring: \(session.hasInputMonitoring ? "Granted" : "Missing")")
                }
                .font(.caption2)
                .foregroundColor(.secondary)
                Spacer()
                Button("Refresh") {
                    session.refreshPermissions()
                }
                .controlSize(.small)
            }
            Divider()
            HStack {
                Spacer()
                Button("Quit AntiDive") {
                    session.shutdown()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
    }
}
