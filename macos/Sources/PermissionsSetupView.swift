import AppKit
import Combine
import SwiftUI

/// macOS privacy permissions AntiDive uses. The first three are required for a session;
/// microphone and speech are only needed for voice features.
enum AppPermission: CaseIterable, Identifiable {
    case accessibility
    case screenRecording
    case inputMonitoring
    case microphone
    case speechRecognition

    var id: Self { self }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen Recording"
        case .inputMonitoring: return "Input Monitoring"
        case .microphone: return "Microphone"
        case .speechRecognition: return "Speech Recognition"
        }
    }

    var purpose: String {
        switch self {
        case .accessibility: return "Read buttons and fields, click and type"
        case .screenRecording: return "See the screen during a session"
        case .inputMonitoring: return "Double-Esc / mouse-move kill switch"
        case .microphone: return "Voice goals and voice stop"
        case .speechRecognition: return "On-device speech to text"
        }
    }

    var isRequired: Bool {
        switch self {
        case .accessibility, .screenRecording, .inputMonitoring: return true
        case .microphone, .speechRecognition: return false
        }
    }

    /// Deep link to the matching pane in System Settings > Privacy & Security.
    var settingsURL: URL? {
        let anchor: String
        switch self {
        case .accessibility: anchor = "Privacy_Accessibility"
        case .screenRecording: anchor = "Privacy_ScreenCapture"
        case .inputMonitoring: anchor = "Privacy_ListenEvent"
        case .microphone: anchor = "Privacy_Microphone"
        case .speechRecognition: anchor = "Privacy_SpeechRecognition"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }
}

/// Setup checklist shown at the top of the control window until every required permission is granted.
struct PermissionsSetupView: View {
    @ObservedObject var session: SessionController
    private let poll = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Set up AntiDive")
                .font(.headline)
            Text("Screen, Accessibility, and Input Monitoring enable desktop control. Microphone and Speech Recognition stay optional and are requested when you use voice.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(AppPermission.allCases) { permission in
                HStack(spacing: 6) {
                    Image(systemName: session.isGranted(permission) ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(session.isGranted(permission) ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(permission.title + (permission.isRequired ? "" : " (voice)"))
                            .font(.caption.bold())
                        Text(permission.purpose)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if !session.isGranted(permission) {
                        Button("Open Settings") {
                            if let url = permission.settingsURL {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack {
                Button(session.setupInProgress ? "Setting up…" : "Set Up") {
                    Task { await session.runPermissionSetup() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.setupInProgress)
                if session.needsRelaunch {
                    Button("Relaunch AntiDive") {
                        session.relaunch()
                    }
                }
            }
            if session.needsRelaunch {
                Text("Screen Recording and Input Monitoring take effect after AntiDive restarts.")
                    .font(.caption2)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.08))
        .cornerRadius(8)
        .onReceive(poll) { _ in
            session.refreshPermissions()
        }
    }
}
