import AppKit
import SwiftUI
import IOKit.hid

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
}

private final class NoWorkflow: WorkflowIntentExecuting {
    func execute(_ intent: WorkflowIntent, phase: InputPhase, context: FrontmostAppContext) -> IntentExecutionResult { .passThrough }
    func releaseHeldInputs() {}
}

private func button(_ handler: RemoteInputHandler, _ usage: Int, _ down: Bool) {
    handler.handleButtonInput(usagePage: 0x0C, usage: UInt32(usage), value: down ? 1 : 0)
}

private func keyEvents() -> [CGEvent] {
    (0..<ScrollCaptureCount()).compactMap { ScrollCaptureEvent($0) }
        .filter { $0.type == .keyDown || $0.type == .keyUp || $0.type == .flagsChanged }
}

@main
private struct WheelVerificationMain {
    @MainActor static func main() throws {
        setbuf(stdout, nil)
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        if !CommandLine.arguments.contains("--input-only") { try saveContract(out) }
        try inputAndLifecycle()
        print("PASS: requested wheel verification contracts")
    }

    private static func saveContract(_ out: URL) throws {
        let url = out.appendingPathComponent("test-config.jsonc")
        let original = """
        {"futureRoot":{"nested":[1,true,"keep"]},
         "settings":{"defaultMode":"g","cursorSpeed":0.8,"futureSetting":42,"appWheel":["Music"]},
         "modes":{"g":{"button.tv":{"action":"appWheel","futureBinding":"keep"},
                        "ring.up":{"action":"keystroke","keys":"up"},
                        "button.siri":{"action":"workflow","intent":"dictationHold"}}}}
        """
        try original.write(to: url, atomically: true, encoding: .utf8)
        let before = try ConfigLoader.load(original)
        expect(before.settings.appWheel == ["Music"], "legacy strings must load")
        let items = [AppWheelItem(name: "复制", action: .keystroke(keys: "cmd+c")),
                     AppWheelItem(name: "网站", action: .launch(app: nil, url: "https://example.com"))]
        var reloaded: Config?
        let watcher = ConfigFileWatcher(url: url) {
            reloaded = try? ConfigLoader.load(String(contentsOf: url))
            CFRunLoopStop(CFRunLoopGetMain())
        }
        let saved = try ConfigStore.saveAppWheel(items, at: url)
        let timeout = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in
            CFRunLoopStop(CFRunLoopGetMain())
        }
        withExtendedLifetime(watcher) { CFRunLoopRun() }
        timeout.invalidate()
        expect(reloaded?.settings.appWheel == items, "atomic save must reach the real hot-reload watcher")
        let reopened = try ConfigLoader.load(String(contentsOf: url))
        expect(reopened == saved && reopened.settings.appWheel == items, "saved entries must reopen")
        var rawBefore = try JSONSerialization.jsonObject(with: Data(original.utf8)) as! [String: Any]
        var rawAfter = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        var beforeSettings = rawBefore["settings"] as! [String: Any]
        var afterSettings = rawAfter["settings"] as! [String: Any]
        beforeSettings.removeValue(forKey: "appWheel"); afterSettings.removeValue(forKey: "appWheel")
        rawBefore["settings"] = beforeSettings; rawAfter["settings"] = afterSettings
        expect(NSDictionary(dictionary: rawBefore).isEqual(to: rawAfter), "save must preserve ALL unrelated fields")
        for action in [Action.appWheel, .workflow(intent: .dictationHold), .pushToTalk(keys: "fn"),
                       .layer("g"), .repeatKey(keys: "up", delay: 0.3, interval: 0.04)] {
            let dataBefore = try Data(contentsOf: url)
            do {
                try ConfigStore.saveAppWheel([AppWheelItem(name: "禁止", action: action)], at: url)
                fatalError("paired/recursive wheel actions must be rejected")
            } catch {}
            let dataAfter = try Data(contentsOf: url)
            expect(dataBefore == dataAfter, "invalid actions must not alter disk")
        }
        try "{broken".write(to: url, atomically: true, encoding: .utf8)
        do { try ConfigStore.saveAppWheel(items, at: url); fatalError("must reject invalid existing config") } catch {}
        let broken = try String(contentsOf: url)
        expect(broken == "{broken", "save must preserve broken original")
        print("PASS: legacy + named entries; whole-object preservation; real watcher reload; rejected save leaves disk unchanged")
    }

    @MainActor private static func inputAndLifecycle() throws {
        // The production button guard is covered by its own input tests. Disable its wall-clock
        // cooldown here so a fresh contact after Select can be exercised without sleeping.
        let oldGuardDuration = RemoteInputHandler.touchGuardDuration
        RemoteInputHandler.touchGuardDuration = 0
        defer { RemoteInputHandler.touchGuardDuration = oldGuardDuration }
        var scheduled: [(Double, () -> Void)] = []
        let wheel = AppWheelController { delay, work in scheduled.append((delay, work)) }
        func runScheduled() {
            let pending = scheduled; scheduled.removeAll()
            pending.forEach { $0.1() }
        }
        let cursor = CursorController()
        let touch = TouchHandler(cursorController: cursor)
        let status = NSStatusBar.system.statusItem(withLength: 0)
        defer { NSStatusBar.system.removeStatusItem(status) }
        let workflow = NoWorkflow()
        let handler = RemoteInputHandler(cursorController: cursor, menuBarManager: MenuBarManager(statusItem: status), workflowExecutor: workflow)
        let executor = MacActionExecutor(workflowExecutor: workflow)
        let config = try ConfigLoader.load("""
        {"settings":{"defaultMode":"g"},"modes":{"g":{
          "button.tv":{"action":"appWheel"},"ring.up":{"action":"keystroke","keys":"up"},
          "button.menu":{"action":"keystroke","keys":"escape"},
          "swipe.right":{"action":"keystroke","keys":"tab"},
          "tap.two":{"action":"keystroke","keys":"tab"}}}}
        """)
        let controller = Controller(engine: MappingEngine(config: config), executor: executor)
        handler.controller = controller
        touch.onSwipe = { direction in
            handler.noteLayerUsedByOtherInput()
            _ = controller.handle(InputEvent(key: "swipe.\(direction.rawValue)"))
        }
        touch.onTwoFingerTap = {
            handler.noteLayerUsedByOtherInput()
            _ = controller.handle(InputEvent(key: "tap.two"))
        }
        let fiveItems = (0..<5).map { AppWheelItem(name: "项目 \($0)", action: .keystroke(keys: "cmd+c")) }
        wheel.configure(apps: fiveItems)
        wheel.onExecute = { executor.execute($0, payload: nil) }
        wheel.onOpenChanged = { open in
            RemoteInputHandler.isAppWheelOpen = open
            touch.appWheelDidChange(isOpen: open)
            if open { handler.prepareForAppWheel() }
        }
        touch.onAppWheelTouch = { position in
            expect(Thread.isMainThread, "wheel selection must be delivered on main")
            wheel.selectTouch(at: position)
        }
        handler.onAppWheelButton = { name in
            if name == "select" { wheel.commit() } else { wheel.cancel() }
        }
        executor.onAppWheel = { wheel.toggle() }
        ScrollCaptureReset()
        button(handler, 0x60, true); button(handler, 0x60, false)
        expect(wheel.isOpen && keyEvents().isEmpty, "TV must open without executing")
        func frame(_ x: Float, _ y: Float, fingers: Int = 1) {
            var contacts = (0..<fingers).map { _ -> MTTouch in
                var t = MTTouch()
                t.state = MTTouchStateTouching
                t.normalizedVector.position.x = x
                t.normalizedVector.position.y = y
                return t
            }
            contacts.withUnsafeMutableBufferPointer {
                touch.handleTouches(touches: $0.baseAddress, count: fingers, timestamp: 1)
            }
        }
        // One regression at the production input/output boundary, parameterized by cancellation
        // button and the motion the same contact makes after the overlay closes.
        func drainTouches() {
            DispatchQueue.main.async { CFRunLoopStop(CFRunLoopGetMain()) }
            CFRunLoopRun()
        }
        func finishContact() {
            touch.handleTouches(touches: nil, count: 0, timestamp: 2)
            drainTouches()
        }
        func eventTypes() -> [CGEventType] {
            (0..<ScrollCaptureCount()).compactMap { ScrollCaptureEvent($0)?.type }
        }
        // Absolute positions and expected indices are fixed independently of sector geometry.
        frame(0.5, 0.5); drainTouches()
        expect(wheel.model.highlighted == nil, "initial centre must stay empty")
        finishContact()
        expect(wheel.model.highlighted == nil, "initial lift must stay empty")
        DispatchQueue.global().sync { frame(0.25, 0.15) }
        drainTouches()
        expect(wheel.model.highlighted == 3, "first background touch frame must select immediately")
        for (x, y, index) in [(Float(0.5), Float(0.9), 0), (0.9, 0.63, 1),
                              (0.75, 0.15, 2), (0.25, 0.15, 3), (0.1, 0.63, 4)] {
            frame(x, y); drainTouches()
            expect(wheel.model.highlighted == index, "five-item direction must select \(index)")
            frame(x, y); drainTouches()
            expect(wheel.model.highlighted == index, "stationary finger must retain \(index)")
        }
        frame(0.5, 0.5); drainTouches()
        expect(wheel.model.highlighted == 4, "centre preserves the last direction")
        finishContact()
        expect(wheel.model.highlighted == 4, "lift preserves the last direction")
        frame(0.9, 0.5, fingers: 2); drainTouches()
        expect(wheel.model.highlighted == 4, "multiple fingers must not select their mean")
        finishContact()
        expect(eventTypes().isEmpty, "wheel touches must not emit pointer, scroll or gesture input")
        let wheelWindow = NSApp.windows.first { $0.contentView is NSHostingView<AppWheelView> }!
        expect(wheelWindow.ignoresMouseEvents, "real mouse input must pass through the overlay")
        for point in [NSPoint(x: 0, y: 0), NSPoint(x: 300, y: 300)] {
            // AppKit-only events, never CGEventPost or desktop injection.
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: wheelWindow.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0)!
            NSApp.sendEvent(event)
            drainTouches()
            expect(wheel.model.highlighted == 4, "mouse movement must not change the touch selection")
        }
        print("PASS: five fixed directions, first frame, stationary/centre/lift retention, multi-touch and mouse independence")

        frame(0.5, 0.9) // Queued on purpose; close and reopen before main consumes it.
        wheel.cancel(); wheel.open()
        drainTouches()
        expect(wheel.model.highlighted == nil, "old queued touch must not select in a reopened wheel")
        frame(0.9, 0.63); drainTouches()
        expect(wheel.model.highlighted == 1, "new round must accept its own touch")
        finishContact()
        for (count, positions) in [
            (1, [(Float(0.5), Float(0.9), 0), (0.1, 0.5, 0)]),
            (4, [(0.5, 0.9, 0), (0.9, 0.5, 1), (0.5, 0.1, 2), (0.1, 0.5, 3)]),
            (8, [(0.5, 0.9, 0), (0.8, 0.8, 1), (0.9, 0.5, 2), (0.8, 0.2, 3),
                 (0.5, 0.1, 4), (0.2, 0.2, 5), (0.1, 0.5, 6), (0.2, 0.8, 7)])
        ] {
            wheel.configure(apps: (0..<count).map { AppWheelItem(name: "项目 \($0)", action: .keystroke(keys: "cmd+c")) })
            wheel.open()
            for (x, y, index) in positions {
                frame(x, y); drainTouches()
                expect(wheel.model.highlighted == index, "\(count)-item direction must select \(index)")
            }
            finishContact()
        }
        frame(0.5, 0.9)
        wheel.configure(apps: fiveItems); wheel.open(); drainTouches()
        expect(wheel.model.highlighted == nil, "reload invalidates old touch and starts empty")
        frame(0.5, 0.9)
        handler.setRemoteDevice(nil)
        expect(!wheel.isOpen, "disconnect closes the wheel")
        wheel.open(); drainTouches()
        expect(wheel.model.highlighted == nil, "disconnect invalidates queued selection")
        finishContact()
        print("PASS: 1/4/8-item directions; stale touch rejected after reopen, reload and disconnect")

        let motions: [(String, [(Float, Float, Int)])] = [
            ("tap", [(0.7, 0.5, 1)]),
            ("swipe", [(0.3, 0.5, 1), (0.8, 0.5, 1)]),
            ("two-finger tap", [(0.7, 0.5, 2)]),
            ("two-finger scroll", [(0.5, 0.5, 2), (0.5, 0.8, 2)]),
            ("ring scroll", [(0.9, 0.5, 1), (0.85, 0.7, 1), (0.7, 0.85, 1), (0.5, 0.9, 1)]),
            ("partial lift", [(0.7, 0.5, 2), (0.7, 0.5, 1), (0.7, 0.5, 1)])
        ]
        wheel.cancel()
        for (name, usage) in [("TV", 0x60), ("Back", 0x40)] {
            for (motion, frames) in motions {
                button(handler, 0x60, true); button(handler, 0x60, false)
                frame(0.5, 0.5); frame(0.7, 0.5)
                button(handler, usage, true); button(handler, usage, false)
                expect(!wheel.isOpen, "cancellation must close before the contact ends")
                ScrollCaptureReset()
                for (x, y, fingers) in frames { frame(x, y, fingers: fingers) }
                finishContact()
                let leaked = eventTypes()
                print("TRACE: continuous contact \(name) / \(motion): events=\(leaked.map(\.rawValue))")
                expect(leaked.isEmpty, "R1: \(name) cancellation leaked \(motion) from the old contact")

                ScrollCaptureReset()
                for (x, y, fingers) in frames { frame(x, y, fingers: fingers) }
                finishContact()
                let resumed = eventTypes().filter { $0 != .mouseMoved }
                switch motion {
                case "tap":
                    expect(resumed == [.leftMouseDown, .leftMouseUp], "new contact must click normally")
                case "swipe", "two-finger tap", "partial lift":
                    expect(resumed == [.keyDown, .keyUp] && keyEvents().allSatisfy {
                        $0.getIntegerValueField(.keyboardEventKeycode) == 48
                    }, "new contact must dispatch its configured gesture normally")
                default:
                    expect(!resumed.isEmpty && resumed.allSatisfy { $0 == .scrollWheel }, "new contact must scroll normally")
                }
                print("PASS: \(name) / \(motion): old contact isolated; next contact restored")
            }
        }
        ScrollCaptureReset()
        button(handler, 0x60, true); button(handler, 0x60, false)
        frame(0.9, 0.5); frame(0.85, 0.7); frame(0.7, 0.85)
        touch.handleTouches(touches: nil, count: 0, timestamp: 2)
        frame(0.5, 0.5, fingers: 2); frame(0.5, 0.7, fingers: 2)
        touch.handleTouches(touches: nil, count: 0, timestamp: 2)
        expect(ScrollCaptureCount() == 0,
               "wheel touch must not output mouse movement, scroll, tap or swipe")
        drainTouches()
        ScrollCaptureReset()
        frame(0.5, 0.9); drainTouches()
        frame(0.5, 0.5); drainTouches()
        expect(wheel.model.highlighted == 0, "centre press must retain the touched option")
        button(handler, 0x80, true); button(handler, 0x80, true)
        button(handler, 0x80, false); button(handler, 0x80, false)
        let copyEvents = keyEvents()
        print("TRACE: confirm events=\(copyEvents.map { [$0.type.rawValue, UInt32($0.getIntegerValueField(.keyboardEventKeycode))] }) open=\(wheel.isOpen)")
        expect(copyEvents.count == 4, "one confirmation emits one complete cmd+c pair")
        expect(copyEvents.map { $0.getIntegerValueField(.keyboardEventKeycode) } == [55,8,8,55], "shortcut must target expected keys")
        expect(copyEvents.map(\.type) == [.flagsChanged,.keyDown,.keyUp,.flagsChanged], "no held modifier remains")
        expect(!copyEvents.last!.flags.contains(.maskCommand), "shortcut must release command modifier")
        expect(!wheel.isOpen && !RemoteInputHandler.isAppWheelOpen && !cursor.isClickActive, "confirm fully closes modal")
        expect((0..<ScrollCaptureCount()).allSatisfy { ScrollCaptureEvent($0)?.type != .leftMouseDown }, "select must not leak mouse down")
        ScrollCaptureReset()
        frame(0.3, 0.5); frame(0.8, 0.5); finishContact()
        expect(eventTypes().isEmpty, "confirm must isolate its held contact until lift")
        frame(0.5, 0.5); frame(0.55, 0.52); drainTouches()
        expect(eventTypes().contains(.mouseMoved), "next contact must resume cursor movement")
        finishContact()
        ScrollCaptureReset()
        button(handler, 0x60, true); button(handler, 0x60, false)
        frame(0.5, 0.5); drainTouches()
        button(handler, 0x80, true); button(handler, 0x80, false)
        finishContact()
        expect(!wheel.isOpen && ScrollCaptureCount() == 0, "empty centre only closes")
        button(handler, 0x60, true); button(handler, 0x60, false)
        button(handler, 0x40, true); button(handler, 0x40, false)
        expect(!wheel.isOpen && ScrollCaptureCount() == 0, "cancel and release must not send Escape")
        button(handler, 0x60, true); button(handler, 0x60, false)
        button(handler, 0x60, true); button(handler, 0x60, false)
        expect(!wheel.isOpen, "second TV press toggles off")
        button(handler, 0x60, true); button(handler, 0x60, false)
        runScheduled()
        expect(wheel.isOpen && wheel.model.presented, "old close must not hide rapid reopen")
        let windows = NSApp.windows.filter { $0.contentView is NSHostingView<AppWheelView> }
        expect(windows.count == 1 && windows[0].isVisible, "reopened window remains visible")
        button(handler, 0x42, true); button(handler, 0x42, false)
        expect(!wheel.isOpen && keyEvents().isEmpty, "modal arrow and its release must be consumed")
        button(handler, 0x42, true); button(handler, 0x42, false)
        expect(keyEvents().map { $0.getIntegerValueField(.keyboardEventKeycode) } == [126,126], "arrow resumes after close")
        wheel.configure(apps: [AppWheelItem(name: "缺失应用", action: .launch(app: "/missing/absent.app", url: nil))])
        wheel.open(); frame(0.5, 0.9); drainTouches(); wheel.commit()
        expect(wheel.model.failure == "缺失应用", "missing app must be explained")
        runScheduled()
        expect(!wheel.isOpen && !RemoteInputHandler.isAppWheelOpen, "failure timeout must clear modal flag")
        wheel.open(); frame(0.5, 0.9); drainTouches(); wheel.commit(); wheel.cancel(); wheel.open()
        runScheduled()
        expect(wheel.isOpen && wheel.model.presented, "old failure timeout must not close a new wheel")
        wheel.cancel(); runScheduled()
        print("PASS: decoded HID button pairs; once-only shortcut; cancel/release isolation; arrows resume; stale deadlines")
    }
}
