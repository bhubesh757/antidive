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
        Text("Mode: \(modeName)")
        Text("Goal: \(session.goalText.isEmpty ? "None yet" : session.goalText)")
            .lineLimit(2)
        Text("Target: \(session.targetAppName)")
        Text("Progress: \(session.stepCount) steps · \(session.lastActionSummary)")
            .font(.caption)
        Divider()
        Menu("Mode") {
            Button(session.dryRunEnabled && !session.guideModeEnabled ? "✓ Dry Run" : "Dry Run") {
                session.dryRunEnabled = true
                session.guideModeEnabled = false
            }
            Button(!session.dryRunEnabled && !session.guideModeEnabled ? "✓ Drive" : "Drive") {
                session.dryRunEnabled = false
                session.guideModeEnabled = false
            }
            Button(session.guideModeEnabled ? "✓ Guide" : "Guide") {
                session.dryRunEnabled = false
                session.guideModeEnabled = true
            }
        }
        .disabled(session.isRunning)
        Menu("Action speed") {
            ForEach(ActionSpeed.allCases) { speed in
                Button(session.actionSpeed == speed ? "✓ \(speed.rawValue)" : speed.rawValue) {
                    session.actionSpeed = speed
                }
                .disabled(session.isRunning)
            }
        }
        .disabled(session.isRunning)
        Button("Show Control Window") {
            openWindow(id: "main")
            NSApp?.activate(ignoringOtherApps: true)
        }
        if session.isRunning {
            Button("Stop Task") { session.stopSession() }
        } else {
            Button("Start Task") { session.startSession() }
        }
        Button("Hide Overlay") { session.overlay.hide() }
        Divider()
        Button("Quit AntiDive") {
            session.shutdown()
            NSApplication.shared.terminate(nil)
        }
    }

    private var modeName: String {
        if session.guideModeEnabled { return "Guide" }
        return session.dryRunEnabled ? "Dry Run" : "Drive"
    }
}

private struct AntiDiveControlView: View {
    private enum ControlMode: String, CaseIterable, Identifiable {
        case dryRun = "Dry Run"
        case drive = "Drive"
        case guide = "Guide"

        var id: String { rawValue }
    }

    @ObservedObject var session: SessionController
    @ObservedObject var voice: VoiceController

    private var selectedMode: ControlMode {
        if session.guideModeEnabled { return .guide }
        return session.dryRunEnabled ? .dryRun : .drive
    }

    private var modeBinding: Binding<ControlMode> {
        Binding(
            get: { selectedMode },
            set: { mode in
                session.dryRunEnabled = mode == .dryRun
                session.guideModeEnabled = mode == .guide
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: session.isRunning ? "eye.fill" : "eye.circle")
                    .font(.title2)
                Text("AntiDive")
                    .font(.headline)
                Spacer()
                Text(selectedMode.rawValue.uppercased())
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(modeColor.opacity(0.2))
                    .cornerRadius(4)
            }
            if !session.setupComplete {
                PermissionsSetupView(session: session)
            }
            ModelSettingsView(session: session)
            Divider()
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
                TextField("Goal (type or press ⌘D)", text: $session.goalText)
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
                .keyboardShortcut("d", modifiers: .command)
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
                    .fixedSize(horizontal: false, vertical: true)
                if voice.needsDictationSetup {
                    Button("Open Dictation Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            }
            Picker("Mode", selection: modeBinding) {
                ForEach(ControlMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(session.isRunning)
            Text(modeDescription)
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Action speed")
                    .font(.caption)
                Picker("Action speed", selection: $session.actionSpeed) {
                    ForEach(ActionSpeed.allCases) { speed in
                        Text(speed.rawValue).tag(speed)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(session.isRunning)
            }
            .help("Controls the pause after each action so you can follow along.")

            TextField("Custom instructions (optional)", text: $session.customInstructions)
                .textFieldStyle(.roundedBorder)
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
                    .keyboardShortcut(.return, modifiers: .command)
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

    private var modeColor: Color {
        switch selectedMode {
        case .dryRun: return .green
        case .drive: return .orange
        case .guide: return .blue
        }
    }

    private var modeDescription: String {
        switch selectedMode {
        case .dryRun:
            return "Plans actions and previews targets without sending mouse or keyboard input."
        case .drive:
            return "Controls the selected app; sensitive actions pause for native confirmation."
        case .guide:
            return "Points out targets and explains steps. It never sends input."
        }
    }
}
