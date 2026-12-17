import AppKit
import ApplicationServices
import CoreGraphics

/// Shares the existing media-listener lifecycle and app permissions. All AX IPC runs off the event/main thread.
/// No clipboard, transcripts, field values, lengths, or dynamic AX labels are logged.
final class RemoteDictationAutoSend {
    static let shared = RemoteDictationAutoSend()

    private struct Target: Equatable {
        let pid: pid_t
        let app: AXUIElement
        let window: AXUIElement
        let composer: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pid == rhs.pid && CFEqual(lhs.window, rhs.window) && CFEqual(lhs.composer, rhs.composer)
        }
    }

    enum CancellationReason: String {
        case externalCancellation = "external-cancellation"
        case tapDisabled = "tap-disabled"
        case appChanged = "app-changed"
        case stopped, physicalInput = "physical-input", physicalFn = "physical-fn"
        case untrustedPaste = "untrusted-paste", pasteRejected = "paste-rejected"
        case targetUnavailable = "target-unavailable", targetChanged = "target-changed"
        case observerUnavailable = "observer-unavailable", focusChanged = "focus-changed"
        case epochChanged = "epoch-changed", roundEnded = "round-ended"
        case finalCheckFailed = "final-check-failed", sendConsumed = "send-consumed"
    }

    private let queue = DispatchQueue(label: "com.hypervibe.remote-dictation", qos: .userInitiated)
    private var round = RemoteDictationRound<Target>()
    private var timer: DispatchSourceTimer?
    private var observer: AXObserver?
    private var activationObserver: NSObjectProtocol?
    private var eventTap: CFMachPort?
    private var eventSource: CFRunLoopSource?
    private var roundGeneration: UInt64 = 0
    private var enabled = false
    private var epoch: UInt64 = 0
    private var focusRevision: UInt64 = 0
    private var checkedFocusRevision: UInt64 = 0
    private var typelessPID: pid_t?
    private let epochLock = NSLock()

    // Invalidations are visible even while a slow AX request is in flight on the worker.
    private func version() -> UInt64 {
        epochLock.lock(); defer { epochLock.unlock() }; return epoch
    }
    private func focusVersion() -> UInt64 {
        epochLock.lock(); defer { epochLock.unlock() }; return focusRevision
    }
    private func isTypeless(_ pid: pid_t) -> Bool {
        epochLock.lock(); defer { epochLock.unlock() }; return typelessPID == pid
    }
    private func invalidate() {
        epochLock.lock(); epoch &+= 1; epochLock.unlock()
    }

    func start() {
        guard eventTap == nil else { return }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged,
                    .leftMouseDown, .rightMouseDown, .otherMouseDown]
            .reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        // Typeless was observed at the session tap; posts at that level can bypass the HID tap.
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                         options: .listenOnly, eventsOfInterest: mask,
                                         callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let sender = Unmanaged<RemoteDictationAutoSend>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                sender.cancel(reason: .tapDisabled)
                if let tap = sender.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else { sender.input(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            rmDebug("[auto-send] input-observation-unavailable")
            return
        }
        eventTap = tap
        eventSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let source = eventSource { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        CGEvent.tapEnable(tap: tap, enable: true)
        queue.async { self.enabled = true }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.cancel(reason: .appChanged) }
    }

    func stop() {
        invalidate()
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = eventSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        eventTap = nil; eventSource = nil
        if let token = activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            activationObserver = nil
        }
        queue.async { self.enabled = false; self.clear(.stopped) }
    }

    func cancel(reason: CancellationReason = .externalCancellation) {
        invalidate()
        queue.async { self.clear(reason) }
    }

    /// Called only at the actual remote workflow Fn-down edge, before posting its synthetic event.
    func remoteBegan() {
        let generation = version()
        let application = NSWorkspace.shared.frontmostApplication
        queue.async {
            guard self.enabled, generation == self.version(), let application,
                  let bundle = application.bundleIdentifier,
                  RemoteDictationRound<Target>.allowedBundles.contains(bundle),
                  let target = self.capture(application),
                  let value = Self.attribute(target.composer, kAXValueAttribute) as? String,
                  generation == self.version() else {
                self.clear(.targetUnavailable); rmDebug("[auto-send] target-unavailable"); return
            }
            if let previous = self.round.target {
                guard previous == target else { self.clear(.targetChanged); return }
            } else {
                guard self.observe(target) else {
                    self.clear(.observerUnavailable); rmDebug("[auto-send] focus-observation-unavailable"); return
                }
            }
            let typeless = NSRunningApplication.runningApplications(withBundleIdentifier: "now.typeless.desktop")
            self.epochLock.lock()
            self.typelessPID = typeless.count == 1 ? typeless.first?.processIdentifier : nil
            self.epochLock.unlock()
            self.roundGeneration = generation
            self.round.remoteBegan(target: target, bundle: bundle, value: value, now: self.now)
            self.startTimer()
            rmDebug("[auto-send] remote-round-pending")
        }
    }

    /// The tap copies only scalar metadata; no AX calls, workspace lookups or waits here.
    func input(type: CGEventType, event: CGEvent) {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let pid = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        let targetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        let own = pid == getpid()
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            cancel(reason: .physicalInput); return
        }
        // HyperVibe Fn is keyDown/keyUp, not necessarily flagsChanged. Physical Fn always revokes.
        if code == 63 {
            if !own { cancel(reason: .physicalFn) }
            return
        }
        let commandV = code == 9 && event.flags.contains(.maskCommand)
        if commandV && (type == .keyDown || type == .keyUp) {
            guard isTypeless(pid) else { cancel(reason: .untrustedPaste); return }
            let generation = version()
            queue.async {
                guard generation == self.version(), generation == self.roundGeneration, let target = self.round.target else { return }
                let source = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                guard source == "now.typeless.desktop", targetPID == target.pid else {
                    self.clear(.untrustedPaste); return
                }
                self.round.paste(sourceBundle: source, target: target, keyDown: type == .keyDown, now: self.now)
                if self.round.target == nil { self.clear(.pasteRejected) }
                // Do not inspect text inside this callback: the app must receive keyUp first.
            }
            return
        }
        if type == .keyDown { cancel(reason: .physicalInput) }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.sample() }
        self.timer = timer
        timer.resume()
    }

    private func sample() {
        let generation = version()
        guard generation == roundGeneration, let target = round.target else { clear(.epochChanged); return }
        let focusRevision = focusVersion()
        // A notification arriving during AX IPC must be checked before any Return can be posted.
        guard focusRevision == checkedFocusRevision else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
              let window = Self.element(target.app, kAXFocusedWindowAttribute), CFEqual(window, target.window),
              let focus = Self.element(target.app, kAXFocusedUIElementAttribute),
              Self.acceptsFocus(focus, composer: target.composer),
              Self.matches(target.composer, bundle: NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier),
              let value = Self.attribute(target.composer, kAXValueAttribute) as? String else {
            clear(.targetChanged); return
        }
        let focused = Self.acceptsFocus(focus, composer: target.composer)
        guard generation == version() else { clear(.epochChanged); return }
        guard focusRevision == focusVersion() else { return }
        let validUntil = round.validUntil ?? now
        var candidateRound = round
        let send = candidateRound.shouldSend(target: target, value: value, focused: focused, now: now)
        if send {
            // Resolve uniqueness and actual focus again after observing the changed value.
            guard let application = NSWorkspace.shared.frontmostApplication,
                  application.processIdentifier == target.pid,
                  let current = capture(application), current == target,
                  let focus = Self.element(target.app, kAXFocusedUIElementAttribute),
                  Self.acceptsFocus(focus, composer: target.composer),
                  Self.attribute(target.composer, kAXValueAttribute) as? String == value,
                  now < validUntil, generation == version(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { clear(.finalCheckFailed); return }
            guard focusRevision == focusVersion() else { return }
            // Consume before posting. An unvalidated notification waits for the next sample;
            // a failed post is never retried.
            round = candidateRound
            clear(.sendConsumed)
            guard generation == version(), focusRevision == focusVersion() else { return }
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false) else { return }
            down.flags = []; up.flags = []
            down.postToPid(target.pid); up.postToPid(target.pid)
            rmDebug("[auto-send] return-posted")
        } else {
            round = candidateRound
            if round.target == nil { clear(.roundEnded) }
        }
    }

    private func clear(_ reason: CancellationReason) {
        let hadRound = round.target != nil || timer != nil
        round.cancel()
        timer?.cancel(); timer = nil
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        if hadRound { rmDebug("[auto-send] round-cleared reason=\(reason.rawValue)") }
    }

    private func observe(_ target: Target) -> Bool {
        var created: AXObserver?
        guard AXObserverCreate(target.pid, { observer, element, notification, context in
            guard let context else { return }
            Unmanaged<RemoteDictationAutoSend>.fromOpaque(context).takeUnretainedValue()
                .focusChanged(observer: observer, element: element, notification: notification as String)
        }, &created) == .success, let created else { return false }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification] {
            guard AXObserverAddNotification(created, target.app, name as CFString, context) == .success else {
                return false
            }
        }
        observer = created
        checkedFocusRevision = focusVersion()
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        return true
    }

    private static func acceptsFocus(_ focus: AXUIElement, composer: AXUIElement) -> Bool {
        isWithin(focus, composer)
            || (attribute(focus, kAXRoleAttribute) as? String == kAXGroupRole
                && isWithin(composer, focus))
    }

    private func focusChanged(observer: AXObserver, element: AXUIElement, notification: String) {
        epochLock.lock()
        focusRevision &+= 1
        let revision = focusRevision
        epochLock.unlock()
        queue.async {
            defer { self.checkedFocusRevision = revision }
            guard let currentObserver = self.observer, CFEqual(observer, currentObserver),
                  let target = self.round.target else { return }
            // Check the delivered element as well as current state: away-and-back notifications
            // must revoke even if AX already reports the original focus again when this runs.
            let sameElement = notification == kAXFocusedWindowChangedNotification
                ? CFEqual(element, target.window) : Self.acceptsFocus(element, composer: target.composer)
            guard sameElement,
                  let window = Self.element(target.app, kAXFocusedWindowAttribute), CFEqual(window, target.window),
                  let focus = Self.element(target.app, kAXFocusedUIElementAttribute),
                  Self.acceptsFocus(focus, composer: target.composer) else {
                self.invalidate()
                self.clear(.focusChanged)
                return
            }
        }
    }

    private func capture(_ application: NSRunningApplication) -> Target? {
        let app = AXUIElementCreateApplication(application.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.1)
        guard let window = Self.element(app, kAXFocusedWindowAttribute),
              let focus = Self.element(app, kAXFocusedUIElementAttribute) else { return nil }
        var candidates: [AXUIElement] = []
        var visited: [AXUIElement] = []
        var stack = [window]
        let deadline = now + 3
        while let item = stack.popLast() {
            guard visited.count < 1800, now < deadline else { return nil }
            if visited.contains(where: { CFEqual($0, item) }) { continue }
            visited.append(item)
            // Never arm through a dialog or sheet, even if the underlying composer is exposed.
            let role = Self.attribute(item, kAXRoleAttribute) as? String
            if role == kAXSheetRole || role == "AXDialog" { return nil }
            if Self.matches(item, bundle: application.bundleIdentifier) { candidates.append(item) }
            stack.append(contentsOf: Self.attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        }
        guard candidates.count == 1, let composer = candidates.first,
              Self.acceptsFocus(focus, composer: composer) else { return nil }
        return Target(pid: application.processIdentifier, app: app, window: window,
                      composer: composer)
    }

    private static func matches(_ item: AXUIElement, bundle: String?) -> Bool {
        guard attribute(item, kAXRoleAttribute) as? String == kAXTextAreaRole,
              attribute(item, kAXEnabledAttribute) as? Bool != false,
              let parent = element(item, kAXParentAttribute),
              attribute(parent, kAXRoleAttribute) as? String == kAXGroupRole else { return false }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(item, kAXFocusedAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        let title = attribute(item, kAXTitleAttribute) as? String
        let description = attribute(item, kAXDescriptionAttribute) as? String
        switch bundle {
        case "org.example.team":
            return title == "消息" && description == "消息"
                && attribute(item, "AXPlaceholderValue") as? String == "给主 Agent 发消息"
        case "com.openai.codex":
            return title == "和 Codex 一起工作" && description == "和 Codex 一起工作"
        default: return false
        }
    }

    private static func isWithin(_ child: AXUIElement, _ ancestor: AXUIElement) -> Bool {
        var current: AXUIElement? = child
        for _ in 0..<48 {
            guard let item = current else { return false }
            if CFEqual(item, ancestor) { return true }
            current = element(item, kAXParentAttribute)
        }
        return false
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
        return value
    }
    private static func element(_ item: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(item, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
