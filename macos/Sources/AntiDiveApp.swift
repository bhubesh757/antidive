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
            AntiDiveControlView(session: session, voice: session.voice)
                .frame(minWidth: 360, idealWidth: 400, minHeight: 320)
                .padding(16)
        }
        .windowResizability(.contentSize)

        MenuBarExtra("AntiDive", systemImage: session.isRunning ? "eye.fill" : "eye.circle") {
            MenuBarContent(session: session)
        }
    }
}

private struct MenuBarContent: View {
    @ObservedObject var session: SessionController
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("Status: \(session.statusMessage)")
        Text("Target: \(session.targetAppName)")
        Divider()
        Button("Show Control Window") {
            openWindow(id: "main")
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

private struct AntiDiveControlView: View {
    @ObservedObject var session: SessionController
    @ObservedObject var voice: VoiceController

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
            if !session.setupComplete {
                PermissionsSetupView(session: session)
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
            HStack {
                TextField("Goal (type or press Mic)", text: $session.goalText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 230)
                    .disabled(session.isRunning)
                Button(action: {
                    if voice.isDictating { voice.stopDictation() } else { voice.startDictation() }
                }) {
                    Image(systemName: voice.isDictating ? "mic.fill" : "mic")
                        .foregroundColor(voice.isDictating ? .red : .primary)
                }
                .disabled(session.isRunning)
                .help(voice.isDictating ? "Stop dictating" : "Dictate goal (on-device)")
            }
            if voice.isDictating {
                Text(voice.transcript.isEmpty ? "Listening..." : voice.transcript)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if let voiceError = voice.lastError {
                Text(voiceError)
                    .font(.caption2)
                    .foregroundColor(.red)
            }
            Toggle("Dry-Run Mode (safe)", isOn: $session.dryRunEnabled)
                .disabled(session.isRunning)
            Toggle("Guide Mode (teach only, never acts)", isOn: $session.guideModeEnabled)
                .disabled(session.isRunning)
            Toggle("Voice stop (say \"stop\")", isOn: $session.voiceStopEnabled)
                .disabled(session.isRunning)
            Toggle("Speak steps", isOn: $session.speakStepsEnabled)
                .disabled(session.isRunning)
            Text(session.voiceStopEnabled
                 ? "Kill switch: double-Esc, say \"stop\", or move mouse (>20 px)"
                 : "Kill switch: double-Esc or move mouse (>20 px)")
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
                    Text("Microphone: \(session.hasMicrophone ? "Granted" : "Not granted")")
                    Text("Speech: \(session.hasSpeechRecognition ? "Granted" : "Not granted")")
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
                Button("Reset Memory") {
                    session.resetMemory()
                }
                Spacer()
                Button("Quit AntiDive") {
                    session.shutdown()
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
        }
        .task {
            await session.autoSetupIfNeeded()
        }
    }
}
