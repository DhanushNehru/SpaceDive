import AppKit

/// Look, decide, act, repeat.
@MainActor
final class Agent: ObservableObject {
    @Published var draft = ""                 // here, not @State: that macro needs full Xcode
    @Published var status = ""
    @Published var running = false
    @Published var listening = false
    @Published var trusted = AXIsProcessTrusted()
    @Published var approval: String?          // set while waiting for the user to allow a risky action

    let brain = Brain()
    private let voice = Voice()
    private var silence: Task<Void, Never>?
    var highlight: (CGRect?, String) -> Void = { _, _ in }
    var hideBar: (Bool) -> Void = { _ in }
    private var job: Task<Void, Never>?
    private var answer: CheckedContinuation<Bool, Never>?
    private var lastUserInput = Date.distantPast
    private static let maxSteps = 25

    /// Runs whatever is in the box, typed or spoken.
    func submit() {
        stopListening()
        let task = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        if !task.isEmpty { run(task) }
    }

    // MARK: Voice

    func listen() {
        guard trusted, !running, !listening else { return }
        listening = true
        brain.warmUp()
        draft = ""
        status = ""
        Task {
            do {
                try await voice.start { text in
                    self.draft = text
                    self.submitAfterSilence(1.6)
                }
                if listening { submitAfterSilence(10) } else { voice.stop() }   // cancelled while macOS was asking
            } catch {
                listening = false
                status = error.localizedDescription
            }
        }
    }

    func stopListening() {
        silence?.cancel()
        voice.stop()
        listening = false
    }

    /// Restarted on every new word, so it only fires once the user stops talking.
    private func submitAfterSilence(_ seconds: Double) {
        silence?.cancel()
        silence = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { submit() }
        }
    }

    // MARK: Running

    func run(_ task: String) {
        stop()
        running = true
        status = "Looking…"
        job = Task {
            let result: String
            do { result = try await loop(task) } catch { result = error.localizedDescription }
            if Task.isCancelled { return }     // stop() has already updated the UI
            status = result
            running = false
        }
    }

    func stop() {
        guard running else { return }
        job?.cancel()
        decide(false)
        highlight(nil, "")
        hideBar(false)
        running = false
        status = "Stopped"
    }

    func decide(_ ok: Bool) {
        approval = nil
        answer?.resume(returning: ok)
        answer = nil
    }

    /// The user always wins: any real mouse or key input makes the agent wait, then look again.
    func userDidInput() { lastUserInput = Date() }

    private func loop(_ task: String) async throws -> String {
        guard AXIsProcessTrusted() else { trusted = false; return "" }
        var history: [String] = []
        while history.count < Self.maxSteps {
            while Date().timeIntervalSince(lastUserInput) < 1 { try await Task.sleep(for: .milliseconds(200)) }
            let seenAt = Date()
            guard let screen = Screen.capture() else { return "No app in front" }
            status = history.isEmpty ? "Thinking…" : status
            let act = try await brain.next(task: task, history: history, screen: screen.text)
            try Task.checkCancellation()

            // The user touched something, or switched app, while the model was thinking: that plan is stale.
            if lastUserInput > seenAt || NSWorkspace.shared.frontmostApplication != screen.app { continue }

            let summary = act.summary(screen)
            if act.action == .done { return act.text.isEmpty ? "Done" : act.text }
            status = summary.prefix(1).uppercased() + summary.dropFirst()
            let frame = screen.element(act.id)?.frame
            if act.action == .point { highlight(frame, act.text); return act.text }
            if history.suffix(2).filter({ $0 == summary }).count == 2 { return "Stuck repeating: \(summary)" }

            highlight(frame, "")
            if act.needsApproval(screen) {
                approval = summary
                let ok = await withCheckedContinuation { answer = $0 }
                try Task.checkCancellation()
                if !ok { highlight(nil, ""); return "Not done: you declined to \(summary)" }
            } else {
                try await Task.sleep(for: .milliseconds(350))   // long enough to see the highlight and object
                if lastUserInput > seenAt { highlight(nil, ""); continue }
            }
            let began = Date()
            // Our own ring and bar must not be in the way of the mouse.
            highlight(nil, "")
            var hidden = act.action == .draw
            if hidden { hideBar(true); try await Task.sleep(for: .milliseconds(150)) }
            var failure = await act.perform(on: screen) { self.lastUserInput > began }
            if failure == Input.covered, !hidden {
                hidden = true
                hideBar(true)
                try await Task.sleep(for: .milliseconds(150))
                failure = await act.perform(on: screen) { self.lastUserInput > began }
            }
            if hidden { hideBar(false) }
            // The result is invisible to the model, which would only draw it again.
            if act.action == .draw, failure == nil { return "Done, I drew it." }
            history.append(failure.map { "\(summary) FAILED: \($0)" } ?? summary)
            try await Task.sleep(for: .milliseconds(act.action == .open_app || act.action == .open_url ? 1500 : 500))
        }
        return "Stopped after \(Self.maxSteps) steps"
    }
}
