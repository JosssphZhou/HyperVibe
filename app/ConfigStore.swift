//
//  ConfigStore.swift
//  HyperVibe (config engine integration)
//
//  Loads the user config from ~/.config/remoteflow/config.jsonc, bootstrapping a
//  commented default on first run. Uses an embedded default string (not a bundled
//  resource) so it works whether launched as a bare binary or an .app.
//

import Foundation

enum ConfigStore {
    static var path: URL {
        if let i = CommandLine.arguments.firstIndex(of: "--edit-profile"),
           i + 1 < CommandLine.arguments.count, CommandLine.arguments[i+1].hasPrefix("/"), CommandLine.arguments[i+1].hasSuffix(".jsonc") {
            return URL(fileURLWithPath: CommandLine.arguments[i+1])
        }
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/remoteflow", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("config.jsonc")
    }

    /// Read the config file, writing the default template on first run.
    static func loadOrBootstrapText() -> String {
        if let text = try? String(contentsOf: path, encoding: .utf8) { return text }
        return minimalFallback
    }

    /// Parse the on-disk config; falls back to a minimal valid config if it is broken,
    /// so the app never ends up with no engine at all.
    static func loadConfig() -> Config {
        if let cfg = try? ConfigLoader.load(loadOrBootstrapText()) { return cfg }
        NSLog("[siriRemote] config invalid — using empty fallback")
        return (try? ConfigLoader.load(minimalFallback))!
    }

    /// Serialize `config` back to `config.jsonc` (pretty-printed JSON via `ConfigWriter`; comments
    /// are NOT preserved — once edited via the UI the file is machine-managed). Writes atomically
    /// (temp file + rename), so a reader never sees a half-written file.
    ///
    /// The ConfigFileWatcher WILL fire after this write and hot-reload — but it reloads the exact
    /// same values, and nothing in the reload path (`SiriRemoteApp`'s watcher closure) writes the
    /// file, so there is no save→reload→save loop.
    enum SaveError: Error { case existingFileUnparseable }

    static func save(_ config: Config) throws {
        let text = try ConfigWriter.serialize(config)
        // Guard 1: never write a config the loader would reject (would drop the app to the empty
        // fallback while a broken file sits on disk).
        _ = try ConfigLoader.load(text)
        // Guard 2 (data-loss): if the file on disk currently exists but does NOT parse — e.g. a
        // hand-edit typo the app is temporarily running the empty fallback for — REFUSE to overwrite
        // it. The user's real modes/bindings are still in that file; a UI write (built from the
        // fallback) would erase them. The edit is rejected until the user fixes the file.
        if let existing = try? String(contentsOf: path, encoding: .utf8),
           (try? ConfigLoader.load(existing)) == nil {
            throw SaveError.existingFileUnparseable
        }
        // Back up the current good file before overwriting — a one-level safety net.
        if let existing = try? Data(contentsOf: path) {
            try? existing.write(to: path.appendingPathExtension("bak"))
        }
        try text.write(to: path, atomically: true, encoding: .utf8)
    }

    /// Patch the latest on-disk document, preserving unrelated and unknown fields verbatim in value.
    /// A stale settings window must never write its older copy of the remote's bindings.
    @discardableResult
    static func saveAppWheel(_ items: [AppWheelItem], at url: URL = path) throws -> Config {
        let existing = try String(contentsOf: url, encoding: .utf8)
        _ = try ConfigLoader.load(existing)
        var root = try JSONSerialization.jsonObject(with: Data(JSONC.strip(existing).utf8)) as! [String: Any]
        var settings = root["settings"] as! [String: Any]
        settings["appWheel"] = try JSONSerialization.jsonObject(with: ConfigWriter.encoder().encode(items))
        root["settings"] = settings
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let config = try ConfigLoader.load(String(decoding: data, as: UTF8.self))
        try Data(existing.utf8).write(to: url.appendingPathExtension("bak"), options: .atomic)
        try data.write(to: url, options: .atomic)
        return config
    }

    static let minimalFallback =
        "{ \"settings\": { \"defaultMode\": \"global\" }, \"modes\": { \"global\": {} } }"

    /// Shipped default. Bindings here OVERRIDE HyperVibe's native button behavior;
    /// anything left unbound falls through to native (push-to-talk, click/drag, etc.).
    /// Empty by default so nothing native is clobbered until you opt in.
    static let defaultTemplate = """
    {
      // siriRemote config — edit and save; changes hot-reload live.
      // Event keys: ring.up ring.down ring.left ring.right
      //             swipe.up swipe.down swipe.left swipe.right tap.two
      //             button.select button.menu button.tv button.siri button.playPause
      //             button.volumeUp button.volumeDown button.back
      //             button.nextTrack button.prevTrack button.mute button.power
      //   Long-press: add ".hold" to any button/ring key — e.g. button.menu.hold, ring.up.hold.
      //     Multi-stage: also ".hold2" / ".hold3" for deeper holds. Release-to-select — keep
      //     holding to reach a deeper stage; the deepest stage reached fires when you let go.
      //   Multi-tap: add ".double" or ".triple". Only the deepest count reached fires. Binding a
      //     ".triple" delays THAT key's double by one doubleTapWindow (a 3rd tap may still be
      //     coming); nothing else is affected and the plain tap is never delayed.
      // Actions: keystroke(keys) workflow(intent) media(key) mouse(op) launch(app|url)
      //          shell(command) applescript(script) mode(to) layer(to)
      //   layer(to): the bound key becomes a layer key — TAP it to toggle that mode sticky
      //     (persists until tapped again), or HOLD it and press other keys for momentary use.
      // A binding OVERRIDES native behavior; unbound buttons stay native.
      "settings": {
        "defaultMode": "global",
        "cursorSpeed": 0.6,          // lower = slower / less sensitive
        "cursorDeadzone": 0.006,     // higher = more jitter ignored, easier to hold & click
        "clickRiseThreshold": 0.1,   // contact rise counted as a press (lower = freezes more readily)
        "pressMoveMax": 0.025,       // finger move above this cancels a stray press-freeze
        "holdThreshold": 0.5,        // seconds held → stage 1 (".hold"). Fires on RELEASE (release-to-select).
        "holdThreshold2": 1.0,       // seconds held → stage 2 (".hold2"), a deeper hold
        "holdThreshold3": 1.6,       // seconds held → stage 3 (".hold3"), the deepest hold
        // Circular scroll (iPod wheel): circle a finger on the OUTER ring to scroll.
        "circularScroll": {
          "enabled": true,
          "minRadius": 0.35,         // only touches this far from center count (outer ring)
          "startThreshold": 0.35,    // radians to rotate before scrolling starts
          "pixelsPerRadian": 107,    // scroll pixels per radian of rotation (speed)
          "scrollEase": 0.3,         // scroll smoothing (smaller = smoother / laggier)
          "invert": false            // flip if it scrolls the wrong way
        }
      },

      // Per-app auto-switch: frontmost app's bundle id -> mode name.
      "appProfiles": {
        // "com.microsoft.VSCode": "vscode",
        // "com.apple.iWork.Keynote": "keynote",
        "default": "global"
      },

      "modes": {
        // Empty by default — nothing is mapped. Add your own bindings, e.g. (uncomment):
        "global": {
          // "ring.up":     { "action": "keystroke", "keys": "up" },
          // "ring.down":   { "action": "keystroke", "keys": "down" },
          // "button.tv":   { "action": "shell", "command": "open -a Safari" },
          // "swipe.left":  { "action": "keystroke", "keys": "cmd+[" },
          // "swipe.right": { "action": "keystroke", "keys": "cmd+]" }
        }
        // Per-app example (uncomment, and add the bundle id to appProfiles above):
        // ,"vscode": { "inherits": "global",
        //   "ring.up": { "action": "keystroke", "keys": "cmd+p" } }
      }
    }
    """
}

enum RemoteLearning {
    static let picked = Notification.Name("RemoteFlow.Picked")
    static var active = false
}
func rf(_ english: String, _ chinese: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? chinese : english
}

private let labels = [
    "App Wheel": "应用轮盘",
    "Ring ↑ · hold": "圆环 ↑ 长按",
    "Dictation Hold": "按住听写",
    "Close Window": "关闭窗口",
    "Full Screen": "全屏",
    "primary": "确认",
    "cancel": "取消",
    "interrupt": "中断",
    "dictationHold": "按住听写",
    "toggleCodexChrome": "切换 Codex 与 Chrome",
    "playpause": "播放或暂停",
    "next": "下一首",
    "previous": "上一首",
    "volup": "音量加",
    "voldown": "音量减",
    "mute": "静音",
    "click": "单击",
    "rightclick": "右键单击",
    "scroll": "滚动",
    "move": "移动",
    "left": "左",
    "right": "右",
    "Inherited": "继承",
    "Control Center": "控制中心",
    "Sleep / Wake": "睡眠或唤醒",
    "Move · Scroll · Swipe": "移动、滚动与轻扫",
    "Controls": "按键",
    "Tuning": "触控",
    "Wheel": "轮盘",
    "Status: Connected ✓": "已连接 ✓",
    "Status: Disconnected": "未连接",
    "Settings…": "设置…",
    "Quit": "退出",
    "Connected": "已连接",
    "Waiting": "等待连接",
    "Loading config…": "正在载入配置…",
    "Remote not connected": "遥控器未连接",
    "Battery": "电量",
    "Firmware": "固件",
    "Serial": "序列号",
    "Bluetooth address": "蓝牙地址",
    "Vendor / Product": "厂商与产品",
    "Device": "设备",
    "Speed": "速度",
    "Steadiness": "稳定性",
    "Find cursor on shake": "晃动查找指针",
    "Focus app under cursor": "聚焦指针下的应用",
    "Cursor": "指针",
    "Slow-move factor": "慢速倍率",
    "Fast-move factor": "快速倍率",
    "Slow threshold": "慢速阈值",
    "Fast threshold": "快速阈值",
    "Pointer Acceleration": "指针加速",
    "Press sensitivity": "按压灵敏度",
    "Move tolerance": "移动容差",
    "Click": "点按",
    "Long-press time": "长按时间",
    "Double-tap speed": "双击速度",
    "Spaces Mode timeout": "桌面切换超时",
    "Buttons": "按键",
    "Circular scroll": "环形滚动",
    "Circular Scroll": "环形滚动",
    "Outer ring only": "外环范围",
    "Start resistance": "启动阻力",
    "Scroll speed": "滚动速度",
    "Smoothness": "平滑度",
    "Speed response": "速度响应",
    "Slow gain": "慢速增益",
    "Fast gain": "快速增益",
    "Curve shape": "响应曲线",
    "Reverse direction": "反向滚动",
    "Start at login": "登录时启动",
    "Startup": "启动",
    "Reset to defaults": "恢复默认设置",
    "Global": "全局",
    "Add…": "添加…",
    "App profile": "应用配置",
    "Layer": "按键层",
    "uses mode": "使用配置",
    "Cancel": "取消",
    "Create": "创建",
    "Choose": "选择",
    "Custom": "自定义",
    "System": "系统",
    "Clickpad": "触控圆盘",
    "Gestures": "手势",
    "Center click": "中心键",
    "Touch surface": "触控面",
    "Siri / voice": "语音键",
    "Play / Pause": "播放与暂停",
    "Mute": "静音",
    "Volume +": "音量加",
    "Volume −": "音量减",
    "TV": "电视键",
    "Back": "返回",
    "Power": "电源",
    "Two-finger tap": "双指轻点",
    "EDIT": "编辑",
    "Tap": "单按",
    "Double-tap": "双击",
    "Triple-tap": "三击",
    "Hold": "长按",
    "Hold ··": "长按第二段",
    "Hold ···": "长按第三段",
    "Action": "操作",
    "None": "未设置",
    "Keystroke": "快捷键",
    "Push to talk": "按住说话",
    "Workflow": "工作流",
    "Media": "媒体",
    "Mouse": "鼠标",
    "Launch app": "打开应用",
    "Open URL": "打开网址",
    "Shortcut": "快捷指令",
    "Key sequence": "连续快捷键",
    "Switch space": "切换桌面",
    "Brightness": "亮度",
    "Mode": "模式",
    "Repeat key": "连续按键",
    "Full screen": "全屏",
    "Minimise": "最小化",
    "Close window": "关闭窗口",
    "App wheel": "应用轮盘",
    "Keys & media": "键盘与媒体",
    "Apps & web": "应用与网站",
    "Scripting": "脚本",
    "Modes & layers": "模式与按键层",
    "opens the radial launcher (settings.appWheel)": "打开应用轮盘",
    "toggles the frontmost window": "切换当前窗口全屏状态",
    "minimises the frontmost window": "最小化当前窗口",
    "presses the window's red close button": "关闭当前窗口",
    "fires on press AND on release": "按下和松开时各执行一次",
    "This input is handled natively and isn't remappable here.": "请在触控设置中调整。",
    "Move up": "上移",
    "Move down": "下移",
    "Edit": "编辑",
    "Delete": "删除",
    "Add item…": "添加项目…",
    "Edit wheel item": "编辑轮盘项目",
    "Name": "名称",
    "Type": "类型",
    "Application": "应用",
    "Keyboard shortcut": "快捷键",
    "Website": "网址",
    "App path or bundle ID": "应用路径或 Bundle ID",
    "Choose app…": "选择应用…",
    "Save": "保存",
    "Touch the ring to select, press the center to open, or press Back to cancel.": "电视键打开或关闭；触摸圆环选择，抬手保留选项，按中心确认，返回键取消。打开时不会执行项目。",
    "Items run clockwise from the top. We recommend up to eight.": "按列表顺序从顶部顺时针排列。建议最多放 8 项，便于识别和选择。",
    "Add an app, shortcut or website to the wheel.": "轮盘还没有项目。添加常用应用、快捷键或网址后即可使用。",
    "App not found. Choose another app.": "找不到此应用，请重新选择。",
    "Changes apply immediately. Shortcuts go to the active app.": "保存后立即生效。快捷键发送给当前正在使用的应用。",
    "App not found. Install it later or choose another app.": "找不到此应用。可以保留项目，安装后再使用，或重新选择。",
    "Example: cmd+shift+p or return": "例如 cmd+shift+p 或 return",
    "Join keys with +. The wheel closes after running the shortcut.": "组合键使用 + 连接，执行一次后关闭轮盘。",
    "Choose app": "选择应用",
    "Configuration unavailable. Try again later.": "配置尚未加载，请稍后重试。",
    "Ring ↑": "圆环 ↑",
    "Ring ↓": "圆环 ↓",
    "Ring ←": "圆环 ←",
    "Ring →": "圆环 →",
    "Swipe ↑": "轻扫 ↑",
    "Swipe ↓": "轻扫 ↓",
    "Swipe ←": "轻扫 ←",
    "Swipe →": "轻扫 →",
]
func tr(_ key: String) -> String { rf(key, labels[key] ?? key) }
