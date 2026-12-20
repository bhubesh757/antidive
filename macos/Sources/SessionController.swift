import Foundation

/// Coordinates a bounded desktop-agent session in the macOS shell:
/// capture -> AX prune -> IPC /step -> approval UI -> dry-run/live executor -> kill switch.
@MainActor
final class SessionController: ObservableObject {
    @Published var dryRunEnabled = true
    @Published var isRunning = false
    @Published var goalText = ""
    @Published var statusMessage = "Idle (dry_run ON)"
    @Published var lastActionSummary = "None"
    @Published var stepCount = 0

    let axExtractor = AXExtractor()
    let screenCapture = ScreenCaptureService()
    let overlay = OverlayWindowController()
    let killSwitch = KillSwitchMonitor()
    private let approvals = ApprovalDialogController()
    private lazy var executor = ActionExecutor(overlay: overlay, killSwitch: killSwitch)

    private var hasSessionConsent = false
    private var runTask: Task<Void, Never>?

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
        let activeExecutor = executor
        isRunning = true
        stepCount = 0
        statusMessage = sessionDryRun ? "Running (dry_run ON)" : "Running (LIVE)"
        screenCapture.resetDiffBaseline()

        killSwitch.start { [weak self] in
            if !sessionDryRun {
                // Release held modifiers/mouse synchronously on abort (< 150 ms target)
                // before hopping to MainActor for UI cleanup.
                activeExecutor.releaseAllInputs()
            }
            Task { @MainActor [weak self] in
                self?.handleKillSwitchTriggered()
            }
        }

        runTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(goal: trimmedGoal, dryRun: sessionDryRun)
        }
    }

    func stopSession() {
        runTask?.cancel()
        runTask = nil
        killSwitch.stop()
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

    private func runLoop(goal: String, dryRun: Bool) async {
        defer {
            killSwitch.stop()
            isRunning = false
        }

        let client: BrainIPCClient
        do {
            client = try BrainIPCClient()
            _ = try await client.resetSession()
        } catch {
            statusMessage = "Brain IPC error"
            return
        }

        let policy = try? await client.fetchPolicy()
        let maxSteps = policy?.max_steps ?? 15
        var noDiffStreak = 0

        for step in 1...maxSteps {
            if Task.isCancelled || killSwitch.isAborted {
                statusMessage = "Aborted"
                return
            }

            let frame = await screenCapture.captureLatestFrame(force: step == 1)
            let diffPct = frame?.diffPercent ?? 100.0
            let imagePath = (frame?.didChange ?? false) ? frame?.imagePath : nil
            let snapshot = axExtractor.captureFrontmostSnapshot(
                dryRun: dryRun,
                goal: goal,
                screenDiffPct: diffPct,
                imagePath: imagePath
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

            var approved = false
            if command.risk == .confirm || command.action == "request_confirmation" {
                approved = approvals.confirmSensitiveAction(command: command, activeApp: snapshot.active_app)
                if !approved {
                    statusMessage = "Action denied by user at step \(step)"
                    return
                }
            }

            let status = executor.execute(
                command,
                display: snapshot.display,
                axTree: snapshot.ax_tree,
                dryRunEnabled: dryRun,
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

            try? await Task.sleep(nanoseconds: 250_000_000)
        }

        statusMessage = "Stopped: reached max_steps (\(maxSteps))"
    }
}
