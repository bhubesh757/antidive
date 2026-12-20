import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

enum ActionSpeed: String, CaseIterable, Identifiable {
    case deliberate = "Deliberate"
    case balanced = "Balanced"
    case fast = "Fast"

    var id: String { rawValue }

    var settleDelayNanoseconds: UInt64 {
        switch self {
        case .deliberate: return 800_000_000
        case .balanced: return 250_000_000
        case .fast: return 80_000_000
        }
    }
}

/// Coordinates a bounded desktop-agent session in the macOS shell:
/// capture -> AX prune -> IPC /step -> approval UI -> dry-run/live executor -> kill switch.
@MainActor
final class SessionController: ObservableObject {
    @Published var dryRunEnabled = true
    @Published var guideModeEnabled = false
    @Published var voiceStopEnabled = false
    @Published var speakStepsEnabled = false {
        didSet {
            voice.speechEnabled = speakStepsEnabled
            if !speakStepsEnabled { voice.stopSpeaking() }
        }
    }
    @Published var actionSpeed: ActionSpeed = .balanced
    @Published var customInstructions = "" {
        didSet {
            UserDefaults.standard.set(customInstructions, forKey: "antidive.custom_instructions")
        }
    }
    @Published var isRunning = false
    @Published var goalText = ""
    @Published var statusMessage = "Idle (dry_run ON)"
    @Published var lastActionSummary = "None"
    @Published var targetAppName = "None (switch to an app)"
    @Published var stepCount = 0
    @Published var hasAccessibility = false
    @Published var hasScreenRecording = false
    @Published var hasInputMonitoring = false
    @Published var hasMicrophone = false
    @Published var hasSpeechRecognition = false
    @Published var setupInProgress = false
    @Published var needsRelaunch = false

    let axExtractor = AXExtractor()
    let screenCapture = ScreenCaptureService()
    let overlay = OverlayWindowController()
    let killSwitch = KillSwitchMonitor()
    let voice = VoiceController()
    private let approvals = ApprovalDialogController()
    private lazy var executor = ActionExecutor(overlay: overlay, killSwitch: killSwitch)

    private var hasSessionConsent = false
    private var runTask: Task<Void, Never>?
    private var brainProcess: Process?

    // MARK: Model provider (Gemini via its OpenAI-compatible endpoint)
    static let geminiBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
    private static let geminiKeyAccount = "gemini_api_key"
    private let keychain = KeychainStore()
    @Published private(set) var hasModelKey = false
    @Published var modelName: String = UserDefaults.standard.string(forKey: "antidive.model_name") ?? "gemini-2.5-flash" {
        didSet { UserDefaults.standard.set(modelName, forKey: "antidive.model_name") }
    }
    /// Hands-free: a dictated goal starts the task as soon as you stop speaking.
    @Published var handsFreeEnabled: Bool = UserDefaults.standard.bool(forKey: "antidive.hands_free") {
        didSet { UserDefaults.standard.set(handsFreeEnabled, forKey: "antidive.hands_free") }
    }
    private var lastExternalApp: NSRunningApplication?
    private var appObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?

    init() {
        customInstructions = UserDefaults.standard.string(forKey: "antidive.custom_instructions") ?? ""
        refreshPermissions()
        hasModelKey = ((try? keychain.get(account: Self.geminiKeyAccount)) ?? nil)?.isEmpty == false
        voice.onGoalDictated = { [weak self] text in
            self?.applyDictatedGoal(text)
        }
        captureCurrentExternalAppIfAny()
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                return
            }
            Task { @MainActor [weak self] in
                self?.lastExternalApp = app
                self?.targetAppName = app.localizedName ?? "Unknown"
            }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissions()
            }
        }
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shutdown()
            }
        }
    }

    func refreshPermissions() {
        voice.refreshPermissionStatus()
        // Assign only on change: this runs every second while the setup checklist is visible.
        func update(_ keyPath: ReferenceWritableKeyPath<SessionController, Bool>, _ value: Bool) {
            if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
        }
        update(\.hasAccessibility, axExtractor.hasAccessibilityPermission())
        update(\.hasScreenRecording, screenCapture.hasScreenRecordingPermission())
        update(\.hasInputMonitoring, killSwitch.hasInputMonitoringPermission())
        update(\.hasMicrophone, voice.hasMicPermission)
        update(\.hasSpeechRecognition, voice.hasSpeechPermission)
    }

    /// True when every permission a session needs (not the optional voice ones) is granted.
    var coreSetupComplete: Bool {
        hasAccessibility && hasScreenRecording && hasInputMonitoring
    }

    var setupComplete: Bool {
        coreSetupComplete
    }

    func isGranted(_ permission: AppPermission) -> Bool {
        switch permission {
        case .accessibility: return hasAccessibility
        case .screenRecording: return hasScreenRecording
        case .inputMonitoring: return hasInputMonitoring
        case .microphone: return hasMicrophone
        case .speechRecognition: return hasSpeechRecognition
        }
    }

    private var didAutoSetup = false

    /// Runs the core setup flow once per launch when a required permission is missing.
    /// Voice permissions are requested only when the user starts a voice feature.
    func autoSetupIfNeeded() async {
        refreshPermissions()
        guard !didAutoSetup, !coreSetupComplete else { return }
        didAutoSetup = true
        await runPermissionSetup()
    }

    /// Requests each missing permission in turn using the system prompts. Accessibility is
    /// detected live; Screen Recording and Input Monitoring only apply after a relaunch.
    func runPermissionSetup() async {
        guard !setupInProgress else { return }
        setupInProgress = true
        defer {
            setupInProgress = false
            refreshPermissions()
        }

        if !hasAccessibility {
            statusMessage = "Setup: turn AntiDive on in Accessibility"
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            _ = await waitForPermission(timeoutSeconds: 120, { $0.hasAccessibility })
        }

        if !hasInputMonitoring {
            statusMessage = "Setup: turn AntiDive on in Input Monitoring"
            _ = CGRequestListenEventAccess()
            if !(await waitForPermission(timeoutSeconds: 3, { $0.hasInputMonitoring })) {
                needsRelaunch = true
            }
        }

        if !hasScreenRecording {
            statusMessage = "Setup: turn AntiDive on in Screen Recording"
            _ = CGRequestScreenCaptureAccess()
            if !(await waitForPermission(timeoutSeconds: 3, { $0.hasScreenRecording })) {
                needsRelaunch = true
            }
        }

        refreshPermissions()
        if coreSetupComplete {
            needsRelaunch = false
            statusMessage = "Setup complete. Ready."
        } else if needsRelaunch {
            statusMessage = "Turn AntiDive on in System Settings, then press Relaunch"
        } else {
            statusMessage = "Some permissions are still missing"
        }
    }

    private func waitForPermission(
        timeoutSeconds: Double,
        _ granted: (SessionController) -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            refreshPermissions()
            if granted(self) { return true }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        refreshPermissions()
        return granted(self)
    }

    /// Restarts AntiDive so Screen Recording / Input Monitoring grants take effect.
    func relaunch() {
        let appPath = Bundle.main.bundleURL.path
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", appPath]
        do {
            try helper.run()
        } catch {
            statusMessage = "Relaunch failed. Quit and reopen AntiDive."
            return
        }
        shutdown()
        NSApplication.shared.terminate(nil)
    }

    /// Dictated text only fills the goal field; the user still presses Start.
    private func applyDictatedGoal(_ text: String) {
        guard !isRunning else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        goalText = String(trimmed.prefix(500))
        if handsFreeEnabled {
            statusMessage = "Heard: \(goalText). Starting…"
            startSession()
        } else {
            statusMessage = "Voice goal captured (review, then press Start)"
        }
    }

    // MARK: Model key management (the key lives only in Keychain and the brain's environment)

    func saveModelKey(_ rawKey: String) {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try keychain.set(account: Self.geminiKeyAccount, value: key)
            hasModelKey = true
            statusMessage = "Gemini key saved. Restarting brain…"
            restartBrain()
        } catch {
            statusMessage = "Could not save key to Keychain"
        }
    }

    func removeModelKey() {
        try? keychain.delete(account: Self.geminiKeyAccount)
        hasModelKey = false
        statusMessage = "Gemini key removed (offline mock brain)"
        restartBrain()
    }

    func applyModelName() {
        let trimmed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        modelName = trimmed.isEmpty ? "gemini-2.5-flash" : trimmed
        if hasModelKey { restartBrain() }
    }

    private var desiredAdapter: String { hasModelKey ? "openai_compat" : "mock" }

    private func restartBrain() {
        guard !isRunning else {
            statusMessage = "Stop the task first, then the new model applies"
            return
        }
        Task {
            await stopOwnBrain()
            if await ensureBrainRunning() {
                statusMessage = hasModelKey ? "Brain ready (Gemini \(modelName))" : "Brain ready (offline mock)"
            } else if !statusMessage.hasPrefix("Another") {
                statusMessage = "Brain failed to start"
            }
        }
    }

    private func stopOwnBrain() async {
        guard let proc = brainProcess else { return }
        if proc.isRunning { proc.terminate() }
        for _ in 0..<20 where proc.isRunning {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        brainProcess = nil
        try? await Task.sleep(nanoseconds: 200_000_000)  // let the port free up
    }

    func shutdown() {
        voice.stopAll()
        stopSession()
        if let proc = brainProcess, proc.isRunning {
            proc.terminate()
        }
        brainProcess = nil
    }

    /// Clears everything AntiDive remembers: saved preferences, goal, step history, session
    /// consent (re-asked on next Start), and the brain's session state via POST /reset.
    func resetMemory() {
        if isRunning { stopSession() }
        customInstructions = ""
        UserDefaults.standard.removeObject(forKey: "antidive.custom_instructions")
        goalText = ""
        lastActionSummary = "None"
        stepCount = 0
        hasSessionConsent = false
        statusMessage = "Memory reset"
        Task {
            if let client = try? BrainIPCClient() {
                _ = try? await client.resetSession()
            }
        }
    }

    private func captureCurrentExternalAppIfAny() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp = front
            targetAppName = front.localizedName ?? "Unknown"
        }
    }

    /// Makes sure a brain with the configured adapter is listening, starting the bundled
    /// `Contents/Resources/run_brain.sh` when needed. The Gemini key is read from Keychain and
    /// passed only through the child's environment (never arguments, files or logs).
    private func ensureBrainRunning() async -> Bool {
        if let client = try? BrainIPCClient(), let health = try? await client.health() {
            if health.adapter == desiredAdapter { return true }
            if brainProcess != nil {
                await stopOwnBrain()
            } else {
                statusMessage = "Another brain (\(health.adapter ?? "old")) holds port 8765. Quit it, then retry."
                return false
            }
        }
        guard let scriptURL = Bundle.main.resourceURL?.appendingPathComponent("run_brain.sh"),
              FileManager.default.isExecutableFile(atPath: scriptURL.path) else {
            return false
        }
        let proc = Process()
        proc.executableURL = scriptURL
        var environment = ProcessInfo.processInfo.environment
        let key = (try? keychain.get(account: Self.geminiKeyAccount)) ?? nil
        if let key, !key.isEmpty {
            proc.arguments = ["--mode", "brain", "--adapter", "openai_compat", "--host", "127.0.0.1", "--port", "8765"]
            environment["ANTIDIVE_BASE_URL"] = Self.geminiBaseURL
            environment["ANTIDIVE_MODEL"] = modelName
            environment["ANTIDIVE_API_KEY_ENV"] = "GEMINI_API_KEY"
            environment["GEMINI_API_KEY"] = key
        } else {
            proc.arguments = ["--mode", "brain", "--adapter", "mock", "--host", "127.0.0.1", "--port", "8765"]
        }
        proc.environment = environment
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            brainProcess = proc
        } catch {
            return false
        }
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if let client = try? BrainIPCClient(), let health = try? await client.health(),
               health.adapter == desiredAdapter {
                return true
            }
        }
        return false
    }

    func startSession() {
        guard !isRunning else { return }
        let trimmedGoal = goalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedGoal.isEmpty else {
            statusMessage = "Enter a goal first"
            return
        }

        if !hasSessionConsent {
            guard approvals.confirmScreenCaptureConsent() else {
                statusMessage = "Screen consent declined"
                return
            }
            hasSessionConsent = true
        }

        let sessionDryRun = dryRunEnabled
        let sessionGuideMode = guideModeEnabled
        let sessionSpeed = actionSpeed
        let trimmedPrefs = customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveGoal = trimmedPrefs.isEmpty ? trimmedGoal : "\(trimmedGoal)\n[User preferences: \(trimmedPrefs)]"
        let activeExecutor = executor
        isRunning = true
        stepCount = 0
        statusMessage = sessionGuideMode ? "Running (GUIDE only)" : (sessionDryRun ? "Running (DRY RUN)" : "Running (DRIVE)")
        screenCapture.resetDiffBaseline()

        killSwitch.start(monitorMouse: !sessionDryRun && !sessionGuideMode) { [weak self] in
            if !sessionDryRun && !sessionGuideMode {
                // Release held modifiers/mouse synchronously on abort (< 150 ms target)
                // before hopping to MainActor for UI cleanup.
                activeExecutor.releaseAllInputs()
            }
            Task { @MainActor [weak self] in
                self?.handleKillSwitchTriggered()
            }
        }

        if voiceStopEnabled {
            // Additive safety: voice "stop" takes the exact double-Esc abort path.
            voice.startKillWordListening { [weak self] in
                self?.killSwitch.triggerAbort()
            }
        }

        runTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(goal: effectiveGoal, dryRun: sessionDryRun, guideMode: sessionGuideMode, speed: sessionSpeed)
        }
    }

    func stopSession() {
        runTask?.cancel()
        runTask = nil
        killSwitch.stop()
        voice.stopAll()
        overlay.hide()
        isRunning = false
        statusMessage = "Stopped"
        Task {
            if let client = try? BrainIPCClient() {
                _ = try? await client.sendAbort()
            }
        }
    }

    func checkBrainHealth() {
        Task {
            do {
                guard await ensureBrainRunning() else {
                    statusMessage = "Brain unreachable"
                    return
                }
                let client = try BrainIPCClient()
                let health = try await client.health()
                statusMessage = "Brain \(health.status) (default_dry_run=\(health.default_dry_run))"
            } catch {
                statusMessage = "Brain unreachable"
            }
        }
    }

    private func handleKillSwitchTriggered() {
        runTask?.cancel()
        runTask = nil
        killSwitch.stop()
        voice.stopAll()
        overlay.hide()
        isRunning = false
        statusMessage = "Aborted by kill switch"
        lastActionSummary = "Emergency stop triggered"
        Task {
            if let client = try? BrainIPCClient() {
                _ = try? await client.sendAbort()
            }
        }
    }

    /// Live input actions must land in the user's target app, not AntiDive's own window.
    /// Returns false (with a status message) when no target app is known.
    private func focusTargetIfNeeded(for action: String, dryRun: Bool, guideMode: Bool) async -> Bool {
        guard !dryRun, !guideMode else { return true }
        let inputActions: Set<String> = ["click", "double_click", "right_click", "type_text", "press_key", "scroll"]
        guard inputActions.contains(action) else { return true }
        guard let target = lastExternalApp, !target.isTerminated else {
            statusMessage = "No target app: switch to the app you want AntiDive to control, then Start"
            return false
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            target.activate()
            try? await Task.sleep(nanoseconds: 200_000_000)
            killSwitch.reanchorMouse()
        }
        return true
    }

    private func runLoop(goal: String, dryRun: Bool, guideMode: Bool, speed: ActionSpeed) async {
        defer {
            killSwitch.stop()
            voice.stopListening()
            isRunning = false
        }

        let client: BrainIPCClient
        guard await ensureBrainRunning() else {
            statusMessage = "Brain IPC unavailable (could not start bundled brain)"
            return
        }
        do {
            client = try BrainIPCClient()
            _ = try await client.resetSession()
        } catch {
            statusMessage = "Brain IPC error"
            return
        }

        // Re-anchor mouse once brain startup completes so cursor drift never trips abort early.
        killSwitch.reanchorMouse()

        let policy = try? await client.fetchPolicy()
        let maxSteps = policy?.max_steps ?? 15
        var noDiffStreak = 0

        for step in 1...maxSteps {
            if Task.isCancelled || killSwitch.isAborted {
                statusMessage = "Aborted"
                return
            }

            let preSnapshot = axExtractor.captureFrontmostSnapshot(
                targetApp: lastExternalApp,
                dryRun: dryRun || guideMode,
                goal: goal
            )
            let secureRects: [CGRect] = preSnapshot.ax_tree
                .filter { AntiDiveConstants.blockedRoles.contains($0.role) && $0.bounds.count == 4 }
                .map { CGRect(x: $0.bounds[0], y: $0.bounds[1], width: $0.bounds[2], height: $0.bounds[3]) }

            let frame = await screenCapture.captureLatestFrame(force: step == 1, redactRects: secureRects)
            let diffPct = frame?.diffPercent ?? 100.0
            let imagePath = (frame?.didChange ?? false) ? frame?.imagePath : nil
            let snapshot = SnapshotDTO(
                request_id: preSnapshot.request_id,
                timestamp_ms: preSnapshot.timestamp_ms,
                active_app: preSnapshot.active_app,
                window_title: preSnapshot.window_title,
                display: preSnapshot.display,
                screen_diff_pct: min(100.0, max(0.0, diffPct)),
                image_path: imagePath,
                goal: goal,
                dry_run: dryRun || guideMode,
                ax_tree: preSnapshot.ax_tree
            )

            let command: ActionCommandDTO
            do {
                command = try await client.step(snapshot: snapshot)
            } catch {
                statusMessage = "IPC /step failed at step \(step)"
                return
            }

            if Task.isCancelled || killSwitch.isAborted {
                statusMessage = "Aborted"
                return
            }

            stepCount = step
            lastActionSummary = "Step \(step): \(command.action) (\(command.risk.rawValue))"

            // Speak only the brain's redacted narration, never reason/params/AX text.
            if speakStepsEnabled, let narration = command.narration?.trimmingCharacters(in: .whitespacesAndNewlines),
               !narration.isEmpty {
                voice.speak(String(narration.prefix(120)))
            }

            var approved = false
            if command.risk == .confirm || command.action == "request_confirmation" {
                approved = approvals.confirmSensitiveAction(command: command, activeApp: snapshot.active_app)
                if !approved {
                    statusMessage = "Action denied by user at step \(step)"
                    return
                }
            }

            if !(await focusTargetIfNeeded(for: command.action, dryRun: dryRun, guideMode: guideMode)) {
                return
            }
            let status = executor.execute(
                command,
                display: snapshot.display,
                axTree: snapshot.ax_tree,
                dryRunEnabled: dryRun,
                guideModeEnabled: guideMode,
                userApproved: approved
            )

            if status == .aborted {
                statusMessage = "Aborted"
                return
            }
            if status == .blocked {
                statusMessage = "Blocked by safety gate at step \(step)"
                return
            }
            if status == .staleTarget {
                statusMessage = "Skipped stale target at step \(step)"
                continue
            }
            if status == .guideBlocked {
                statusMessage = "Guide highlight shown (step \(step))"
                return
            }
            if status == .confirmRequired {
                approved = approvals.confirmSensitiveAction(command: command, activeApp: snapshot.active_app)
                if !approved {
                    statusMessage = "Action denied by user at step \(step)"
                    return
                }
                if !(await focusTargetIfNeeded(for: command.action, dryRun: dryRun, guideMode: guideMode)) {
                    return
                }
                let retryStatus = executor.execute(
                    command,
                    display: snapshot.display,
                    axTree: snapshot.ax_tree,
                    dryRunEnabled: dryRun,
                    guideModeEnabled: guideMode,
                    userApproved: true
                )
                if retryStatus == .aborted || retryStatus == .blocked {
                    statusMessage = "Stopped after confirmation (\(retryStatus.rawValue))"
                    return
                }
            }
            if command.action == "finish" {
                statusMessage = command.params["summary"]?.stringValue ?? "Finished"
                return
            }
            if command.action == "ask_user" {
                statusMessage = command.params["question"]?.stringValue ?? "Needs user input"
                return
            }
            if command.action == "highlight_overlay" && dryRun {
                statusMessage = "Dry-run preview shown (step \(step))"
                return
            }

            if step > 1 && diffPct < 1.0 {
                noDiffStreak += 1
                if noDiffStreak >= 2 {
                    statusMessage = "Stall detected (2 no-diff steps)"
                    return
                }
            } else {
                noDiffStreak = 0
            }

            try? await Task.sleep(nanoseconds: speed.settleDelayNanoseconds)
        }

        statusMessage = "Stopped: reached max_steps (\(maxSteps))"
    }
}
