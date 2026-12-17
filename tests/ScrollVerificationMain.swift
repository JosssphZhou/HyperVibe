import Foundation
import CoreGraphics

// Unrelated app dependencies; scrolling, CG event creation and gesture detection are real.
enum RemoteInputHandler {
    static var isAppWheelOpen = false
    static var isInputGuarded = false
    static var isTouchGuarded = false
}
enum Brightness { static func restoreIfDimmed() {} }
func rmDebug(_ message: String) {}

private var failures = 0
private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() { failures += 1; print("FAIL: \(message)") }
}

private func drain() {
    var finished = false
    DispatchQueue.main.async { finished = true }
    while !finished { RunLoop.main.run(until: Date()) }
}

private func events() -> [CGEvent] {
    drain()
    return (0..<ScrollCaptureCount()).compactMap { ScrollCaptureEvent($0) }
        .filter { $0.type == .scrollWheel }
}

private func frame(_ handler: TouchHandler, angle: Double, fingers: Int = 1, radius: Double = 0.45) {
    var touches = (0..<fingers).map { _ -> MTTouch in
        var t = MTTouch()
        t.state = MTTouchStateTouching
        t.normalizedVector.position.x = Float(0.5 + radius * cos(angle))
        t.normalizedVector.position.y = Float(0.5 + radius * sin(angle))
        return t
    }
    touches.withUnsafeMutableBufferPointer {
        handler.handleTouches(touches: $0.baseAddress, count: fingers, timestamp: 1)
    }
}

private func lift(_ handler: TouchHandler) {
    handler.handleTouches(touches: nil, count: 0, timestamp: 2)
}

private func handler(axis: CircularScrollAxis = .vertical, ease: Double = 0.3) -> TouchHandler {
    let h = TouchHandler(cursorController: CursorController())
    h.circularScrollAxis = axis
    h.circularConfig = CircularScrollConfig(enabled: true, minRadius: 0.35,
        startThreshold: 0.2, pixelsPerRadian: 90, scrollEase: ease, invert: false,
        accelMin: 1, accelMax: 1.3)
    return h
}

private func rotate(_ h: TouchHandler) {
    for angle in [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6] { frame(h, angle: angle) }
}

private func assertGesture(_ stream: [CGEvent], horizontal: Bool, label: String) {
    let phases = stream.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) }
    let xs = stream.map { $0.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) }
    let ys = stream.map { $0.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
    let continuous = stream.map { $0.getIntegerValueField(.scrollWheelEventIsContinuous) }
    print("TRACE: \(label) phase=\(phases) x=\(xs) y=\(ys) continuous=\(continuous)")
    expect(phases.count >= 3, "\(label): began/changed/ended must be present: \(phases)")
    expect(phases.first == 1 && phases.last == 4 && phases.dropFirst().dropLast().allSatisfy { $0 == 2 },
           "\(label): complete ordered phase stream: \(phases)")
    expect(stream.allSatisfy { $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 &&
        $0.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 }, "\(label): continuous, no momentum")
    let moving = stream.dropLast()
    let primary: CGEventField = horizontal ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventPointDeltaAxis1
    let other: CGEventField = horizontal ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2
    expect(moving.allSatisfy { horizontal ? $0.getIntegerValueField(primary) < 0 : $0.getIntegerValueField(primary) > 0 }, "\(label): output direction")
    expect(stream.allSatisfy { $0.getIntegerValueField(other) == 0 }, "\(label): no cross-axis movement")
    expect(stream.last?.getIntegerValueField(primary) == 0, "\(label): zero-delta end")
}

@main
private struct ScrollVerificationMain {
    static func main() {
        verifyCircularLifecycle()
        verifyFractionalMovementAndStop()
        verifyNonCircularOutput()
        print(failures == 0 ? "PASS: scroll output verification" : "FAIL: \(failures) scroll assertions")
        exit(failures == 0 ? 0 : 1)
    }

    static func verifyCircularLifecycle() {
        for horizontal in [false, true] {
            for ending in ["lift", "stationary-lift", "stop", "guard", "two-fingers", "mode-switch", "disable"] {
                ScrollCaptureReset()
                let h = handler(axis: horizontal ? .horizontal : .vertical)
                rotate(h)
                switch ending {
                case "stationary-lift":
                    for _ in 0..<30 { frame(h, angle: 0.6) }
                    let axis: CGEventField = horizontal ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventPointDeltaAxis1
                    let total = abs(events().reduce(Int64(0)) { $0 + $1.getIntegerValueField(axis) })
                    expect(horizontal ? (45...46).contains(total) : (34...35).contains(total),
                           "stationary finger settles toward the existing rotation target: \(total)")
                    let count = events().count
                    for _ in 0..<5 { frame(h, angle: 0.6) }
                    expect(events().count == count, "stationary settled finger emits no extra movement")
                    lift(h)
                case "stop": h.stop()
                case "guard":
                    RemoteInputHandler.isTouchGuarded = true
                    frame(h, angle: 0.7)
                    RemoteInputHandler.isTouchGuarded = false
                case "two-fingers": frame(h, angle: 0.7, fingers: 2)
                case "mode-switch":
                    h.circularScrollAxis = horizontal ? .vertical : .horizontal
                    frame(h, angle: 0.7)
                    lift(h)
                case "disable":
                    h.circularConfig.enabled = false
                    frame(h, angle: 0.7)
                default: lift(h)
                }
                assertGesture(events(), horizontal: horizontal, label: "\(horizontal ? "horizontal" : "vertical")/\(ending)")
                let count = events().count
                lift(h)
                h.stop()
                expect(events().count == count, "\(ending): termination is idempotent; no late scroll")
            }
        }
    }

    static func verifyFractionalMovementAndStop() {
        ScrollCaptureReset()
        let h = handler(ease: 1)
        h.circularConfig.accelMax = 1
        frame(h, angle: 0)
        frame(h, angle: 0.1)
        frame(h, angle: 0.3)
        ScrollCaptureReset()
        for i in 1...20 { frame(h, angle: 0.3 + Double(i) * 0.005) }
        let total = events().reduce(Int64(0)) { $0 + $1.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) }
        expect((8...9).contains(total), "subpixel increments accumulate to 9 pixels, within integer quantization: \(total)")
        lift(h)
        _ = events()
        ScrollCaptureReset()
        // A new contact below threshold cannot inherit the previous smoothing target/remainder.
        frame(h, angle: 1)
        frame(h, angle: 1.01)
        frame(h, angle: 1.02)
        expect(events().isEmpty, "fresh contact has no stale scroll")
        h.stop()
    }

    static func verifyNonCircularOutput() {
        ScrollCaptureReset()
        let h = handler()
        frame(h, angle: 0, fingers: 2, radius: 0.1)
        frame(h, angle: 0.3, fingers: 2, radius: 0.1)
        let stream = events()
        expect(stream.count == 1, "two-finger motion emits original wheel event")
        expect(stream.allSatisfy { $0.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 &&
            $0.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 }, "two-finger wheel has no gesture phase")
        expect(stream.first?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 4,
               "two-finger pixel scale is unchanged")
        lift(h)
        expect(events().count == 1, "two-finger lift does not synthesize continuous end")
    }
}
