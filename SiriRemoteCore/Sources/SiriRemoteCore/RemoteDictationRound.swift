import Foundation

/// One remote-participating dictation round. Values live only in this object and are never logged.
/// The platform owns AX identity/focus validation and supplies a monotonic time.
public struct RemoteDictationRound<Target: Equatable> {
    public static var allowedBundles: Set<String> {
        ["org.example.team", "com.openai.codex"]
    }
    private struct Pending {
        let target: Target
        let initialValue: String
        let expires: TimeInterval
        var pasteStarted = false
        var pasteCompleted = false
        var pasteExpires: TimeInterval?
    }
    private var pending: Pending?
    public init() {}
    public var target: Target? { pending?.target }
    public var validUntil: TimeInterval? {
        pending.map { min($0.expires, $0.pasteExpires ?? $0.expires) }
    }

    public mutating func remoteBegan(target: Target, bundle: String, value: String, now: TimeInterval) {
        guard Self.allowedBundles.contains(bundle) else { cancel(); return }
        if let old = pending, now < old.expires {
            // The second press stops the same round; it must not replace the baseline or deadline.
            guard old.target == target, !old.pasteStarted else { cancel(); return }
            return
        }
        pending = Pending(target: target, initialValue: value, expires: now + 120)
    }

    public mutating func paste(sourceBundle: String?, target: Target, keyDown: Bool, now: TimeInterval) {
        guard var round = pending else { return }
        guard sourceBundle == "now.typeless.desktop", round.target == target,
              now < round.expires else { cancel(); return }
        if keyDown {
            guard !round.pasteStarted else { cancel(); return }
            round.pasteStarted = true
            round.pasteExpires = now + 2
        } else {
            guard round.pasteStarted, !round.pasteCompleted else { cancel(); return }
            round.pasteCompleted = true
        }
        pending = round
    }

    /// True consumes the round BEFORE the caller posts Return. No retries after any outcome.
    public mutating func shouldSend(target: Target, value: String, focused: Bool, now: TimeInterval) -> Bool {
        guard let round = pending else { return false }
        guard target == round.target, now < round.expires,
              round.pasteExpires.map({ now < $0 }) ?? true else { cancel(); return false }
        if !round.pasteStarted {
            if value != round.initialValue { cancel() }
            return false
        }
        guard round.pasteCompleted, focused, value != round.initialValue,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        cancel()
        return true
    }

    public mutating func cancel() { pending = nil }
}
