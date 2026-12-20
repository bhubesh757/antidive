import SwiftUI

/// Gemini model + API key settings. The key is typed by the user, saved straight to the macOS
/// Keychain and cleared from the view; it is never displayed again or written anywhere else.
struct ModelSettingsView: View {
    @ObservedObject var session: SessionController
    @State private var keyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AI model")
                    .font(.caption.bold())
                Spacer()
                Text(session.hasModelKey ? "Gemini: key saved" : "Offline mock (no AI)")
                    .font(.caption2.bold())
                    .foregroundColor(session.hasModelKey ? .green : .orange)
            }
            HStack {
                TextField("Model", text: $session.modelName, onCommit: { session.applyModelName() })
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 170)
                    .disabled(session.isRunning)
                SecureField(session.hasModelKey ? "Replace Gemini API key" : "Gemini API key", text: $keyText)
                    .textFieldStyle(.roundedBorder)
                    .disabled(session.isRunning)
                    .onSubmit(save)
                Button("Save", action: save)
                    .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.isRunning)
                if session.hasModelKey {
                    Button("Remove") { session.removeModelKey() }
                        .disabled(session.isRunning)
                }
            }
            Toggle("Hands-free: start as soon as I finish speaking", isOn: $session.handsFreeEnabled)
                .font(.caption)
                .disabled(session.isRunning)
            Text("Get a key at aistudio.google.com. It is stored in your Keychain and only given to the local brain.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        let key = keyText
        keyText = ""
        session.saveModelKey(key)
    }
}
