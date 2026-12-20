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
            AntiDiveControlView(session: session)
                .padding(10)
        }
        .menuBarExtraStyle(.window)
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
            Text("Kill switch: double-Esc or move mouse")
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility: \(session.axExtractor.hasAccessibilityPermission() ? "Granted" : "Missing")")
                Text("Screen Recording: \(session.screenCapture.hasScreenRecordingPermission() ? "Granted" : "Missing")")
                Text("Input Monitoring: \(session.killSwitch.hasInputMonitoringPermission() ? "Granted" : "Missing")")
            }
            .font(.caption2)
            .foregroundColor(.secondary)
            Divider()
            HStack {
                Spacer()
                Button("Quit AntiDive") {
                    session.stopSession()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
    }
}
