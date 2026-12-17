//
//  SettingsView.swift
//  HyperVibe (settings UI)
//
//  Minimal, Apple-style settings window. Every value applies live and persists.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    /// Owned by the model (see `SettingsModel.device`) so the window controller drives its polling.
    @ObservedObject var device: DeviceInfo

    init(model: SettingsModel) {
        self.model = model
        self.device = model.device
    }

    /// Mirrors the real SMAppService registration — never assume the toggle succeeded.
    @State private var launchAtLogin = LaunchAtLogin.state.isOn
    @State private var launchAtLoginError: String?

    private enum Tab: String, CaseIterable { case layout = "Controls", wheel = "Wheel", tuning = "Tuning" }
    @State private var tab: Tab = .layout
    @State private var setup = !FileManager.default.fileExists(atPath: ConfigStore.path.path)
    @State private var problem: String?
    @AppStorage("autoSend") private var autoSend = false
    private var legacy: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/siriremote/config.jsonc")
    }
    private func start(_ source: URL?) {
        do {
            let text = try source.map { try String(contentsOf: $0, encoding: .utf8) } ?? ConfigStore.minimalFallback
            let config = try ConfigLoader.load(text)
            try Data(text.utf8).write(to: ConfigStore.path, options: .withoutOverwriting)
            model.config = config
            model.tune = TuneSettings(seed: config.settings)
            problem = nil
            setup = false
        } catch { problem = error.localizedDescription }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if setup {
                VStack(spacing: 18) {
                    Image(systemName: "appletvremote.gen4").font(.system(size: 54))
                    Text(rf("Set up your remote", "设置遥控器")).font(.title)
                    if let url = Bundle.main.url(forResource: "wheel", withExtension: "jsonc") {
                        Button(rf("Use recommended controls", "使用推荐配置")) { start(url) }.buttonStyle(.borderedProminent)
                    }
                    Button(rf("Start with no bindings", "从空白配置开始")) { start(nil) }
                    if FileManager.default.fileExists(atPath: legacy.path) {
                        Button(rf("Copy my HyperVibe settings", "复制原 HyperVibe 配置")) { start(legacy) }
                        Text(rf("Only import trusted settings. They may run scripts.", "请只导入可信配置，其中可能包含脚本。")).foregroundStyle(.secondary)
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            if let problem { Text(problem).foregroundStyle(.red) }
            tabPicker
            Divider()
            switch tab {
            case .tuning:
                Form {
                    deviceSection
                    cursorSection
                    accelerationSection
                    clickSection
                    circularSection
                    buttonsSection
                    Section {
                        Toggle(rf("Send after Typeless dictation", "Typeless 听写后自动发送"), isOn: $autoSend)
                    } footer: {
                        Text(rf("Presses Return in a recognized Codex input after a remote dictation paste.", "遥控听写内容粘贴到已识别的 Codex 输入框后，自动按回车。"))
                    }
                    startupSection
                    footerSection
                }
                .formStyle(.grouped)
            case .wheel:
                if let config = model.config {
                    AppWheelSettingsView(items: config.settings.appWheel) { items in
                        model.config = try ConfigStore.saveAppWheel(items)
                    }
                } else {
                    Text(tr("Configuration unavailable. Try again later.")).padding()
                }
            case .layout:
                if let config = model.config {
                    LayoutView(config: config, onSave: { newConfig in
                        // Atomic, validated write → hot-reloads → refreshes model.config. A failed
                        // write (invalid config / permissions) leaves the old file intact; log it.
                        do { try ConfigStore.save(newConfig); model.config = newConfig }
                        catch { problem = error.localizedDescription }
                    })
                } else {
                    Spacer()
                    Text(tr("Loading config…")).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        }
        // Flexible height (not fixed) so the window can be shrunk to fit smaller displays — the
        // inner ScrollView/Form then scroll instead of the content being clipped.
        .frame(width: setup ? 550 : tab == .layout ? 1080 : (tab == .wheel ? 680 : 452))
        .frame(minHeight: 480, idealHeight: setup ? 480 : 770, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: tab)
        // Polling start/stop lives in SettingsWindowController — `.onDisappear` never fires for
        // this window (it is cached and only ordered out). Refresh on appear so reopening shows
        // current values immediately, and re-read the login-item registration, which the user may
        // have changed in System Settings → Login Items while the window was closed.
        .onAppear {
            device.refresh()
            launchAtLogin = LaunchAtLogin.state.isOn
        }
        // The remote can connect/disconnect while the window is open; refresh so battery and the
        // interface map do not go stale.
        .onChange(of: model.connected) { _ in device.refresh() }
    }

    // MARK: - Tab switcher

    private var tabPicker: some View {
        Picker("", selection: $tab) {
            ForEach(Tab.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 22).padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.68)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: 50, height: 50)
                .overlay(
                    Image(systemName: "appletvremote.gen4.fill")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.white)
                )
                .shadow(color: Color.accentColor.opacity(0.35), radius: 7, y: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text("RemoteFlow").font(.system(size: 19, weight: .semibold))
                Text("Siri Remote")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            statusPill
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private var statusPill: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.connected ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 7, height: 7)
            Text(model.connected ? tr("Connected") : tr("Waiting"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            if model.connected, let pct = device.battery {
                Divider().frame(height: 9)
                Image(systemName: batterySymbol(pct))
                    .font(.system(size: 11))
                    .foregroundStyle(batteryTint(pct))
                Text("\(pct)%")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(.quaternary))
        .animation(.easeInOut(duration: 0.2), value: device.battery)
    }

    private func batterySymbol(_ pct: Int) -> String {
        switch pct {
        case ..<13:  return "battery.0percent"
        case ..<38:  return "battery.25percent"
        case ..<63:  return "battery.50percent"
        case ..<88:  return "battery.75percent"
        default:     return "battery.100percent"
        }
    }

    private func batteryTint(_ pct: Int) -> Color {
        pct < 20 ? .red : (pct < 40 ? .orange : .secondary)
    }

    // MARK: - Device

    private var deviceSection: some View {
        Section {
            if model.connected {
                if let pct = device.battery {
                    LabeledContent {
                        HStack(spacing: 6) {
                            Image(systemName: batterySymbol(pct)).foregroundStyle(batteryTint(pct))
                            Text("\(pct)%").monospacedDigit()
                        }
                    } label: { rowLabel(tr("Battery"), "bolt.fill") }
                }
                if let fw = device.firmware {
                    LabeledContent {
                        Text(fw).monospacedDigit().foregroundStyle(.secondary)
                    } label: { rowLabel(tr("Firmware"), "cpu") }
                }
                if let addr = device.address {
                    LabeledContent {
                        Text(addr)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } label: { rowLabel(tr("Bluetooth address"), "dot.radiowaves.left.and.right") }
                }
                if let name = device.name {
                    LabeledContent {
                        Text(name)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } label: { rowLabel(tr("Serial"), "number") }
                }
                if let vid = device.vendorID, let pid = device.productID {
                    LabeledContent {
                        Text("\(vid) / \(pid)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } label: { rowLabel(tr("Vendor / Product"), "tag") }
                }
                if !device.interfaces.isEmpty {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(device.interfaces) { i in
                                HStack(spacing: 8) {
                                    Text(i.usageDescription)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 92, alignment: .leading)
                                    Text(i.label).font(.system(size: 11))
                                    Spacer()
                                    Text("in \(i.maxInput) · feat \(i.maxFeature)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        rowLabel("HID interfaces (\(device.interfaces.count))", "list.bullet.indent")
                    }
                }
            } else {
                Text(tr("Remote not connected"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text(tr("Device"))
                Spacer()
                Button {
                    device.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10))
                }
                .buttonStyle(.borderless)
                .disabled(device.refreshing)
                .help(rf("Refresh device information", "刷新设备信息"))
            }
        } footer: {
            Text(rf("Use a Mac microphone for dictation.", "请使用 Mac 的麦克风听写。"))
                .font(.system(size: 11))
        }
    }

    // MARK: - Sections

    private var cursorSection: some View {
        Section {
            slider(icon: "cursorarrow.motionlines", title: tr("Speed"),
                   value: $model.tune.cursorSpeed, range: 0.1...3.0,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "hand.raised.fill", title: tr("Steadiness"),
                   value: $model.tune.cursorDeadzone, range: 0.0...0.02,
                   minIcon: "scribble.variable", maxIcon: "hand.raised.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
            Toggle(isOn: $model.tune.findCursorEnabled) {
                rowLabel(tr("Find cursor on shake"), "cursorarrow.rays")
            }
            Toggle(isOn: $model.tune.focusFollowsCursor) {
                rowLabel(tr("Focus app under cursor"), "macwindow.on.rectangle")
            }
        } header: {
            Text(tr("Cursor"))
        } footer: {
            Text(rf("Higher steadiness ignores finger jitter, so it's easier to hold still and click. Find cursor on shake flashes a ring around the pointer when you rapidly shake it back and forth.\n\nFocus app under cursor makes shortcuts land where you're pointing: rest the cursor on another display and the app there becomes frontmost. Only apps already covering that whole display, fullscreen or maximised — raising one of those changes nothing you can see, while doing this to overlapping windows would reshuffle them as the pointer crossed.", "提高稳定性可减少手指抖动。晃动可定位指针，悬停聚焦适用于占满另一块屏幕的应用。"))
        }
    }

    private var accelerationSection: some View {
        Section {
            slider(icon: "tortoise.fill", title: tr("Slow-move factor"),
                   value: $model.tune.accelMin, range: 0.2...1.0,
                   minIcon: "tortoise.fill", maxIcon: "cursorarrow.motionlines",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "hare.fill", title: tr("Fast-move factor"),
                   value: $model.tune.accelMax, range: 1.0...4.0,
                   minIcon: "cursorarrow.motionlines", maxIcon: "hare.fill",
                   display: { String(format: "%.2f×", $0) })
            slider(icon: "arrow.down.forward", title: tr("Slow threshold"),
                   value: $model.tune.accelLowSpeed, range: 0.002...0.03,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
            slider(icon: "arrow.up.forward", title: tr("Fast threshold"),
                   value: $model.tune.accelHighSpeed, range: 0.02...0.12,
                   minIcon: "tortoise.fill", maxIcon: "hare.fill",
                   display: { String(format: "%.0f", $0 * 1000) })
        } header: {
            Text(tr("Pointer Acceleration"))
        } footer: {
            Text(rf("Slow finger motion moves the cursor less (precision); fast motion moves it more (reach), scaling on top of Speed. The two thresholds mark where the slow and fast ends kick in — below the slow threshold the factor is the slow-move factor, above the fast threshold it's the fast-move factor, smooth between.", "轻移手指可精确定位，快速滑动可跨越更远距离。"))
        }
    }

    private var clickSection: some View {
        Section {
            slider(icon: "hand.tap.fill", title: tr("Press sensitivity"),
                   value: $model.tune.clickRiseThreshold, range: 0.04...0.25,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.2f", $0) })
            slider(icon: "arrow.up.and.down.and.arrow.left.and.right", title: tr("Move tolerance"),
                   value: $model.tune.pressMoveMax, range: 0.01...0.06,
                   minIcon: "smallcircle.filled.circle.fill", maxIcon: "circle",
                   display: { String(format: "%.3f", $0) })
        } header: {
            Text(tr("Click"))
        } footer: {
            Text(rf("Pressing to click freezes the cursor so it doesn't drift. Lower sensitivity freezes more readily; higher move tolerance keeps it from feeling stuck.", "按下时暂时固定指针，避免漂移。"))
        }
    }

    private var buttonsSection: some View {
        Section {
            slider(icon: "clock", title: tr("Long-press time"),
                   value: $model.tune.holdThreshold, range: 0.2...1.2,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.1fs", $0) })
            slider(icon: "hand.tap.fill", title: tr("Double-tap speed"),
                   value: $model.tune.doubleTapWindow, range: 0.15...0.6,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.2fs", $0) })
            slider(icon: "rectangle.on.rectangle", title: tr("Spaces Mode timeout"),
                   value: $model.tune.spacesModeWindow, range: 2.0...15.0,
                   minIcon: "hare.fill", maxIcon: "tortoise.fill",
                   display: { String(format: "%.0fs", $0) })
        } header: {
            Text(tr("Buttons"))
        } footer: {
            Text(rf("Long-press time: how long to hold a button before its \u{201C}.hold\u{201D} fires. Double-tap speed: the window for a second tap to trigger a \u{201C}.double\u{201D} binding instead of a second single press. Spaces Mode timeout: after long-pressing ring-up to arm desktop switching, how long without a left/right switch before it disarms.", "调整长按、连按识别时间及切换桌面的等待时间。"))
        }
    }

    private var circularSection: some View {
        Section {
            Toggle(isOn: $model.tune.circularEnabled) {
                rowLabel(tr("Circular scroll"), "arrow.clockwise")
            }
            if model.tune.circularEnabled {
                slider(icon: "circle.dashed", title: tr("Outer ring only"),
                       value: $model.tune.circularMinRadius, range: 0.15...0.45,
                       minIcon: "smallcircle.filled.circle.fill", maxIcon: "circle",
                       display: { String(format: "%.0f%%", $0 * 100) })
                slider(icon: "timer", title: tr("Start resistance"),
                       value: $model.tune.circularStartThreshold, range: 0.1...1.5,
                       minIcon: "hare.fill", maxIcon: "tortoise.fill",
                       display: { String(format: "%.0f°", $0 * 180 / .pi) })
                slider(icon: "speedometer", title: tr("Scroll speed"),
                       value: $model.tune.circularPixelsPerRadian, range: 40...400,
                       minIcon: "tortoise.fill", maxIcon: "hare.fill",
                       display: { String(format: "%.0f", $0) })
                slider(icon: "wind", title: tr("Smoothness"),
                       value: $model.tune.circularScrollEase, range: 0.1...0.6,
                       minIcon: "tortoise.fill", maxIcon: "hare.fill",
                       display: { String(format: "%.2f", $0) })

                // Velocity gain — shown as a curve, because four numbers do not tell you what the
                // wheel will feel like, and the shape does.
                VStack(alignment: .leading, spacing: 10) {
                    rowLabel(tr("Speed response"), "chart.xyaxis.line")
                    AccelCurveView(accelMin: model.tune.circularAccelMin,
                                   accelMax: model.tune.circularAccelMax,
                                   lowSpeed: model.tune.circularAccelLowSpeed,
                                   highSpeed: model.tune.circularAccelHighSpeed,
                                   curve: model.tune.circularAccelCurve)
                }
                .padding(.vertical, 2)

                slider(icon: "tortoise.fill", title: tr("Slow gain"),
                       value: $model.tune.circularAccelMin, range: 0.1...1.5,
                       minIcon: "minus", maxIcon: "plus",
                       display: { String(format: "%.2f×", $0) })
                slider(icon: "hare.fill", title: tr("Fast gain"),
                       value: $model.tune.circularAccelMax, range: 1.0...5.0,
                       minIcon: "minus", maxIcon: "plus",
                       display: { String(format: "%.2f×", $0) })
                slider(icon: "point.topleft.down.curvedto.point.bottomright.up", title: tr("Curve shape"),
                       value: $model.tune.circularAccelCurve, range: 0.4...4.0,
                       minIcon: "arrow.up.right", maxIcon: "arrow.turn.up.right",
                       display: { String(format: "%.1f", $0) })

                Toggle(isOn: $model.tune.circularInvert) {
                    rowLabel(tr("Reverse direction"), "arrow.left.arrow.right")
                }
            }
        } header: {
            Text(tr("Circular Scroll"))
        } footer: {
            Text(rf("Circle a finger on the pad's outer ring to scroll — like a click wheel.", "沿触控板外环滑动即可滚动。"))
        }
        .animation(.easeInOut(duration: 0.22), value: model.tune.circularEnabled)
    }

    private var startupSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { launchAtLogin },
                set: { wanted in
                    do {
                        try LaunchAtLogin.setEnabled(wanted)
                        launchAtLoginError = nil
                    } catch {
                        launchAtLoginError = error.localizedDescription
                    }
                    // Always re-read the real registration rather than trusting `wanted`, so the
                    // switch cannot sit in a position macOS did not actually accept.
                    launchAtLogin = LaunchAtLogin.state.isOn
                }
            )) {
                rowLabel(tr("Start at login"), "arrow.up.forward.app")
            }
            .disabled(LaunchAtLogin.state == .unavailable)
        } header: {
            Text(tr("Startup"))
        } footer: {
            Text(launchAtLoginError.map { "Couldn't change it: \($0)" }
                 ?? LaunchAtLogin.note
                 ?? rf("Start RemoteFlow when you log in.", "登录 Mac 后自动启动 RemoteFlow。"))
                .font(.system(size: 11))
                .foregroundStyle(launchAtLoginError == nil ? Color.secondary : Color.red)
        }
    }

    private var footerSection: some View {
        Section {
            Button(role: .destructive) {
                withAnimation { model.resetToDefaults() }
            } label: {
                rowLabel(tr("Reset to defaults"), "arrow.counterclockwise")
            }
        } footer: {
            Text(rf("Button, ring, and swipe mappings live in ~/.config/remoteflow/config.jsonc", "按键与手势保存在 ~/.config/remoteflow/config.jsonc"))
                .font(.system(size: 11))
        }
    }

    // MARK: - Reusable rows

    private func rowLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 18)
            Text(tr(title)).font(.system(size: 13))
        }
    }

    private func slider(icon: String, title: String, value: Binding<Double>,
                        range: ClosedRange<Double>, minIcon: String, maxIcon: String,
                        display: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                rowLabel(title, icon)
                Spacer()
                Text(display(value.wrappedValue))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 9) {
                Image(systemName: minIcon).font(.system(size: 11)).foregroundStyle(.tertiary)
                Slider(value: value, in: range)
                Image(systemName: maxIcon).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }
}
