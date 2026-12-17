import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fputs("FAIL: \(message)\n", stderr); exit(1) }
}

private final class PendingEffects: WorkflowEffectSinking {
    var round = RemoteDictationRound<Int>()
    var pending: Bool { round.target != nil }
    func tapKey(_ keys: String) {}
    func focusBottomTextArea(bundleIdentifier: String) -> Bool { true }
    func beginFunctionHold() -> Bool {
        round.remoteBegan(target: 1, bundle: "org.example.team", value: "", now: 0)
        return true
    }
    func endFunctionHold() {}
    func cancelPendingDictation() { round.cancel() }
    func acceptsLatePaste() -> Bool {
        round.paste(sourceBundle: "now.typeless.desktop", target: 1, keyDown: true, now: 1)
        round.paste(sourceBundle: "now.typeless.desktop", target: 1, keyDown: false, now: 1.1)
        return round.shouldSend(target: 1, value: "speech", focused: true, now: 1.2)
    }
    func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) { action() }
    func activateApplication(bundleIdentifier: String) -> Bool { true }
}

@main
private enum AutoSendVerificationMain {
    static func main() {
        cleanupRevokesPendingRound()
        print("PASS: cleanupRevokesPendingRound")
        roundLifecycle()
        print("PASS: roundLifecycle")
        rejectedRounds()
        print("PASS: rejectedRounds")
    }

    static let team = "org.example.team"
    static let typeless = "now.typeless.desktop"

    static func completedPaste(_ round: inout RemoteDictationRound<Int>, target: Int = 1, time: Double = 1) {
        round.paste(sourceBundle: typeless, target: target, keyDown: true, now: time)
        round.paste(sourceBundle: typeless, target: target, keyDown: false, now: time + 0.1)
    }

    static func roundLifecycle() {
        for bundle in [team, "com.openai.codex"] {
            var round = RemoteDictationRound<Int>()
            round.remoteBegan(target: 1, bundle: bundle, value: "draft", now: 0)
            // The stop edge retains the original value, including when keyboard began recording.
            round.remoteBegan(target: 1, bundle: bundle, value: "draft plus speech", now: 0.5)
            completedPaste(&round)
            expect(round.shouldSend(target: 1, value: "draft plus speech", focused: true, now: 1.2), "remote round sends")
            completedPaste(&round, time: 2)
            expect(!round.shouldSend(target: 1, value: "duplicate", focused: true, now: 2.2), "one Return per round")
            round.remoteBegan(target: 1, bundle: bundle, value: "", now: 3)
            completedPaste(&round, time: 4)
            expect(round.shouldSend(target: 1, value: "new round", focused: true, now: 4.2), "next remote round can send")
        }
    }

    static func rejectedRounds() {
        for scenario in ["keyboard", "outside", "manual-paste", "target", "cancel", "timeout",
                         "unchanged", "empty", "no-paste", "no-focus", "late-value", "no-key-up", "editing"] {
            var round = RemoteDictationRound<Int>()
            if scenario != "keyboard" {
                round.remoteBegan(target: 1, bundle: scenario == "outside" ? "com.example.Other" : team,
                                  value: "draft", now: 0)
            }
            if scenario == "cancel" { round.cancel() }
            if scenario == "editing" {
                expect(!round.shouldSend(target: 1, value: "manual edit", focused: true, now: 0.5), "manual edit cannot send")
            }
            if scenario == "manual-paste" {
                round.paste(sourceBundle: "com.apple.finder", target: 1, keyDown: true, now: 1)
            } else if scenario == "no-key-up" {
                round.paste(sourceBundle: typeless, target: 1, keyDown: true, now: 1)
            } else if scenario != "no-paste" {
                completedPaste(&round, target: scenario == "target" ? 2 : 1)
            }
            let value = scenario == "unchanged" ? "draft" : scenario == "empty" ? " \n" : "speech"
            let time: Double = scenario == "timeout" ? 121 : scenario == "late-value" ? 4 : 1.2
            expect(!round.shouldSend(target: 1, value: value, focused: scenario != "no-focus", now: time), "reject \(scenario)")
            // Explicit cancellation is permanent until a fresh remote edge, even if a late paste arrives.
            round.cancel()
            completedPaste(&round, time: time + 1)
            expect(!round.shouldSend(target: 1, value: "late", focused: true, now: time + 1.2), "no retry after \(scenario)")
        }
        var changed = RemoteDictationRound<Int>()
        changed.remoteBegan(target: 1, bundle: team, value: "", now: 0)
        completedPaste(&changed)
        expect(!changed.shouldSend(target: 2, value: "speech", focused: true, now: 1.2), "changed destination")
        expect(!changed.shouldSend(target: 1, value: "speech", focused: true, now: 1.3), "returning to old destination does not restore round")
    }

    static func cleanupRevokesPendingRound() {
        for reason in ["single-button", "all", "after-release", "escape", "interrupt"] {
            let sink = PendingEffects()
            let executor = MacWorkflowIntentExecutor(effects: sink)
            let router = WorkflowInputRouter(executor: executor)
            let context = FrontmostAppContext(bundleIdentifier: "org.example.team")
            expect(router.begin(button: "siri", intent: .dictationHold, context: context), "remote begins")
            expect(sink.pending, "round is pending before cancellation")
            switch reason {
            case "single-button": _ = router.cancel(button: "siri", context: context)
            case "after-release":
                _ = router.end(button: "siri", context: context)
                expect(sink.pending, "normal Fn release preserves pending round")
                router.cancelAll(context: context)
            case "escape": _ = executor.execute(.cancel, phase: .tapped, context: context)
            case "interrupt": _ = executor.execute(.interrupt, phase: .tapped, context: context)
            default: router.cancelAll(context: context)
            }
            expect(!sink.acceptsLatePaste(), "cleanup must prevent a late Typeless paste from sending")
        }
    }
}
