//
//  AppWheel.swift
//  HyperVibe
//
//  A radial single-action launcher, toggled by the configured remote button.
//
//  Opens at the pointer, then selects from the finger's absolute position on the remote pad.
//  The centre and finger lift retain the last direction for Select; a fresh wheel starts empty.
//  Remote touches are owned by the wheel until every finger lifts, including after it closes.
//

import AppKit
import SwiftUI

// MARK: - Model

final class AppWheelModel: ObservableObject {
    @Published var apps: [AppWheelItem] = []
    @Published var icons: [Int: NSImage] = [:]
    /// Last selected touch sector, or nil until the first directional touch.
    @Published private(set) var highlighted: Int?
    /// Set when a committed pick turns out not to be installed: the centre flashes this name as
    /// "not installed" instead of the wheel silently doing nothing. Cleared on the next summon.
    @Published private(set) var failure: String?
    /// The angle the highlight is travelling toward, UNWRAPPED — it keeps accumulating past ±π so
    /// that moving from the last sector to the first sweeps the short way round instead of unwinding
    /// the long way. Kept when the highlight clears, so the wedge fades out where it was rather than
    /// snapping back to the top first.
    @Published private(set) var wedgeAngle: Double = .pi / 2
    /// Drives the summon animation; set once the window is on screen so the wheel grows into place.
    @Published var presented = false

    func setHighlight(_ index: Int?) {
        highlighted = index
        guard let index = index, !apps.isEmpty else { return }
        let step = 2 * Double.pi / Double(apps.count)
        var target = Double.pi / 2 - Double(index) * step
        while target - wedgeAngle > .pi { target -= 2 * .pi }
        while wedgeAngle - target > .pi { target += 2 * .pi }
        wedgeAngle = target
    }

    /// A committed pick that isn't installed: name it as unavailable and drop the highlight, so the
    /// centre reads the failure rather than the (now moot) selection.
    func flagNotInstalled(_ name: String) {
        failure = name
        highlighted = nil
    }

    /// Reset for a fresh summon: start the wedge under wherever the first highlight will be.
    func resetHighlight() {
        highlighted = nil
        failure = nil
        wedgeAngle = .pi / 2
    }

    /// Wheel geometry in points; keep the existing window footprint and icon positions.
    let outerRadius: CGFloat = 152
    let innerRadius: CGFloat = 78
    let side: CGFloat = 326
    /// Normalized pad radius. Moving inward to press Select keeps the previous direction.
    let touchDeadZone: CGFloat = 0.12

    func load(_ items: [AppWheelItem]) {
        apps = items
        icons = Dictionary(uniqueKeysWithValues: items.enumerated().compactMap { index, item in
            ActionVisual.resolve(item.action, nil).image.map { (index, $0) }
        })
    }

    /// Offset from the normalized pad centre, y upwards (MultitouchSupport coordinates).
    /// Sector 0 sits at the top; subsequent sectors run clockwise, matching the icons.
    func sector(atOffset offset: CGPoint) -> Int? {
        guard !apps.isEmpty else { return nil }
        let r = hypot(offset.x, offset.y)
        guard r >= touchDeadZone else { return nil }
        let step = 2 * Double.pi / Double(apps.count)
        // atan2 measures anticlockwise from east; we want clockwise from north.
        var a = Double.pi / 2 - atan2(Double(offset.y), Double(offset.x))
        if a < 0 { a += 2 * .pi }
        return Int((a + step / 2) / step) % apps.count
    }
}

// MARK: - View

struct AppWheelView: View {
    @ObservedObject var model: AppWheelModel

    var body: some View {
        ZStack {
            // The ring is a real BLUR of what is behind it, not a flat wash of black. Liquid glass
            // is mostly this plus two edges: a bright inner rim where light catches, and a soft
            // outer shadow that lifts it off the desktop. A single translucent fill can only ever
            // look like a grey disc, which is what it looked like.
            RingShape(inner: model.innerRadius, outer: model.outerRadius)
                .fill(.ultraThinMaterial)
                .overlay {
                    RingShape(inner: model.innerRadius, outer: model.outerRadius)
                        .fill(
                            LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.10)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                }
                .overlay {
                    // Rim light: brightest at the top, the way a glass torus catches a light above it.
                    RingShape(inner: model.innerRadius, outer: model.outerRadius)
                        .strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1
                        )
                }
                // No drop shadow: a shadow on an annulus falls on the INNER edge as much as the
                // outer one, ringing the hole in grey. The rim light is what lifts it off the
                // desktop; that is enough.
                .frame(width: model.side, height: model.side)

            // The highlight is its own animatable Shape rather than something drawn into the
            // Canvas above, so it can GLIDE between sectors. Popping from one to the next was the
            // thing that read as abrupt; sweeping round the ring is what a radial menu should do.
            WedgeShape(mid: model.wedgeAngle,
                       sweep: 2 * Double.pi / Double(max(model.apps.count, 1)),
                       inner: model.innerRadius,
                       outer: model.outerRadius)
                // FULLY opaque, deliberately. At 0.92 the dark ring beneath showed through and
                // muddied it — a translucent highlight stacked on a translucent ring reads as cheap.
                // Solid selection against a glassy ring is the contrast that makes it look intended.
                .fill(
                    LinearGradient(colors: [Color.accentColor.opacity(1.0),
                                            Color.accentColor.opacity(0.82)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .shadow(color: Color.accentColor.opacity(0.45), radius: 12, y: 2)
                .clipShape(RingShape(inner: model.innerRadius, outer: model.outerRadius))
                .opacity(model.highlighted == nil ? 0 : 1)
                .animation(.spring(response: 0.30, dampingFraction: 0.78), value: model.wedgeAngle)
                .animation(.easeOut(duration: 0.16), value: model.highlighted == nil)

            // A continuous inner rim joins the selected wedge, including while selection changes.
            // Keep the entire two-point stroke on the glass side of the hole.
            Circle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: (model.innerRadius + 2) * 2,
                       height: (model.innerRadius + 2) * 2)

            // Icons, laid out on the ring. Drawn as views rather than into the Canvas so each one
            // can animate its own scale when highlighted.
            ForEach(Array(model.apps.enumerated()), id: \.offset) { i, _ in
                let step = 2 * Double.pi / Double(max(model.apps.count, 1))
                let mid = Double.pi / 2 - Double(i) * step
                let r = (model.innerRadius + model.outerRadius) / 2
                let on = model.highlighted == i
                Group {
                    if let icon = model.icons[i] {
                        Image(nsImage: icon).resizable().frame(width: 54, height: 54)
                    } else {
                        Image(systemName: "app.dashed").font(.system(size: 40))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .scaleEffect((on ? 1.18 : 1.0) * (model.presented ? 1 : 0.4))
                .shadow(color: .black.opacity(on ? 0.45 : 0.25), radius: on ? 8 : 3, y: 2)
                // Radius interpolates from the middle outward, so summoning reads as the icons
                // BLOOMING out of the centre rather than a ring appearing from nowhere. Staggered
                // by index, which is what makes it feel like one motion instead of four.
                .offset(x: CGFloat(cos(mid)) * (model.presented ? r : 0),
                        y: -CGFloat(sin(mid)) * (model.presented ? r : 0))
                .opacity(model.presented ? 1 : 0)
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: on)
                .animation(.spring(response: 0.34, dampingFraction: 0.72)
                            .delay(Double(i) * 0.035), value: model.presented)
            }

            // The middle names what is about to happen, so the wheel never launches something the
            // user did not read. Keep the text directly in the open centre.
            Group {
                if let failed = model.failure {
                    // The pick isn't installed — say so where the name would have been, in a warning
                    // tint, rather than collapsing as if nothing was pressed.
                    Text("『\(failed)』未安装")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.orange)
                } else if let i = model.highlighted, i < model.apps.count {
                    Text(model.apps[i].name)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(model.apps.isEmpty ? "请在设置的轮盘中添加项目" : "触摸圆环选择")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .minimumScaleFactor(0.65)
            .frame(width: 112, height: 60)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        }
        .frame(width: model.side, height: model.side)
        .scaleEffect(model.presented ? 1 : 0.72)
        .opacity(model.presented ? 1 : 0)
        .animation(.spring(response: 0.30, dampingFraction: 0.78), value: model.presented)
    }

    private func point(_ c: CGPoint, _ r: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: c.x + r * CGFloat(cos(angle)), y: c.y - r * CGFloat(sin(angle)))
    }
}

/// The ring itself. `InsettableShape` so it can be stroked along its own border rather than having
/// a second shape drawn on top and hoping the two line up.
struct RingShape: InsettableShape {
    var inner: CGFloat
    var outer: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.addArc(center: c, radius: outer - insetAmount, startAngle: .zero,
                 endAngle: .degrees(360), clockwise: false)
        p.addArc(center: c, radius: inner + insetAmount, startAngle: .degrees(360),
                 endAngle: .zero, clockwise: true)
        return p
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}

/// One annular sector, animatable by its mid-angle.
///
/// Traced as a polyline rather than with `addArc`: `Path` boolean ops need macOS 14 and this must
/// run on 13, and `addArc` measures angles in the view's own y-down space while everything here uses
/// the y-up convention — mixing the two produced a bow tie. One convention, one source of vertices.
struct WedgeShape: Shape {
    var mid: Double
    var sweep: Double
    var inner: CGFloat
    var outer: CGFloat

    var animatableData: Double {
        get { mid }
        set { mid = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let from = mid - sweep / 2, to = mid + sweep / 2
        let steps = 28
        func point(_ r: CGFloat, _ a: Double) -> CGPoint {
            CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y - r * CGFloat(sin(a)))
        }
        var p = Path()
        p.move(to: point(inner, from))
        for k in 0...steps { p.addLine(to: point(outer, from + (to - from) * Double(k) / Double(steps))) }
        for k in 0...steps { p.addLine(to: point(inner, to - (to - from) * Double(k) / Double(steps))) }
        p.closeSubpath()
        return p
    }
}

// MARK: - Controller

final class AppWheelController {
    let model = AppWheelModel()
    private(set) var isOpen = false {
        didSet { if oldValue != isOpen { onOpenChanged?(isOpen) } }
    }
    var onOpenChanged: ((Bool) -> Void)?
    var onExecute: ((Action) -> Void)?
    private var generation = 0
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void

    init(schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }) {
        self.schedule = schedule
    }

    private var window: NSWindow?
    func configure(apps: [AppWheelItem]) {
        if isOpen { close() }
        model.load(apps)
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    /// Summon, centred on the pointer and clamped so the whole wheel stays on its display.
    func open() {
        guard !isOpen else { return }
        ensureWindow()
        guard let window = window, let screen = NSScreen.screens.first else { return }
        generation += 1
        let opening = generation
        isOpen = true

        let cursor = CGEvent(source: nil)?.location ?? .zero
        let centre = clampToDisplay(cursor)
        // Quartz (top-left) → AppKit (bottom-left of the primary screen).
        let originY = screen.frame.maxY - centre.y - model.side / 2
        window.setFrameOrigin(NSPoint(x: centre.x - model.side / 2, y: originY))

        model.resetHighlight()
        model.presented = false
        // The window itself appears instantly and fully opaque: every bit of the entrance is done
        // in SwiftUI, so a window-level fade on top would only wash it out.
        window.alphaValue = 1
        window.orderFrontRegardless()
        schedule(0) { [weak self] in
            guard let self = self, self.isOpen, self.generation == opening else { return }
            self.model.presented = true
        }
    }

    /// Close without acting. Returns whether it was open.
    @discardableResult
    func cancel() -> Bool {
        guard isOpen else { return false }
        close()
        return true
    }

    /// Launch whatever is highlighted, if anything, then close. A highlighted pick that isn't
    /// installed does NOT fail silently — `reportNotInstalled` flashes "not installed" in the wheel's
    /// centre and beeps before it collapses, so the press never reads as the app being frozen.
    func commit() {
        guard isOpen, model.failure == nil else { return }
        guard let index = model.highlighted, model.apps.indices.contains(index) else {
            close()
            return
        }
        let item = model.apps[index]
        guard item.validationMessage == nil else { close(); return }
        if case .launch(let app?, _) = item.action,
           ActionVisual.applicationURL(named: app) == nil {
            reportNotInstalled(item.name)
            return
        }
        // Close before execution; the overlay never becomes key, so shortcuts retain app focus.
        close()
        onExecute?(item.action)
    }

    private func reportNotInstalled(_ app: String) {
        model.flagNotInstalled(app)
        NSSound.beep()
        let failed = generation
        schedule(1.1) { [weak self] in
            guard let self = self, self.generation == failed else { return }
            self.close()
        }
    }

    private func close() {
        generation += 1
        let closing = generation
        isOpen = false
        model.presented = false
        schedule(0.22) { [weak self] in
            guard let self = self, !self.isOpen, self.generation == closing else { return }
            self.window?.orderOut(nil)
        }
    }

    /// Main-thread delivery from TouchHandler. A centre touch or lift leaves the pick intact.
    func selectTouch(at position: CGPoint) {
        guard isOpen, model.failure == nil, position.x.isFinite, position.y.isFinite,
              (0...1).contains(position.x), (0...1).contains(position.y) else { return }
        let offset = CGPoint(x: position.x - 0.5, y: position.y - 0.5)
        if let sector = model.sector(atOffset: offset), sector != model.highlighted {
            model.setHighlight(sector)
        }
    }

    /// Keep the whole wheel on one display, so a summon near an edge is not half off-screen.
    private func clampToDisplay(_ p: CGPoint) -> CGPoint {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success,
              let display = ids.prefix(Int(count)).map({ CGDisplayBounds($0) })
                  .first(where: { $0.contains(p) })
        else { return p }
        let m = model.side / 2 + 8
        return CGPoint(x: min(max(p.x, display.minX + m), display.maxX - m),
                       y: min(max(p.y, display.minY + m), display.maxY - m))
    }

    private func ensureWindow() {
        guard window == nil else { return }
        let rect = NSRect(x: 0, y: 0, width: model.side, height: model.side)
        let win = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true        // real mouse input passes through without selecting
        win.level = .screenSaver
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        win.contentView = NSHostingView(rootView: AppWheelView(model: model))
        window = win
    }
}
