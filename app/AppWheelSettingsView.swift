import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppWheelSettingsView: View {
    let items: [AppWheelItem]
    let onSave: ([AppWheelItem]) throws -> Void
    @State private var editing: Edit?
    @State private var error: String?

    private struct Edit: Identifiable {
        let id = UUID()
        let index: Int?
        let item: AppWheelItem
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("轮盘").font(.title2.bold())
            Text("电视键打开或关闭；触摸圆环选择，抬手保留选项，按中心确认，返回键取消。打开时不会执行项目。")
                .foregroundStyle(.secondary)
            Text("按列表顺序从顶部顺时针排列。建议最多放 8 项，便于识别和选择。")
                .font(.caption).foregroundStyle(.secondary)
            if let error = error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if items.isEmpty {
                Text("轮盘还没有项目。添加常用应用、快捷键或网址后即可使用。")
                    .padding(.vertical, 24).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 10) {
                            if let image = ActionVisual.resolve(item.action, nil).image {
                                Image(nsImage: image).resizable().scaledToFit().frame(width: 28, height: 28)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).fontWeight(.medium)
                                Text(detail(item)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                if case .launch(let app?, _) = item.action,
                                   ActionVisual.applicationURL(named: app) == nil {
                                    Text("找不到此应用，请重新选择。").font(.caption).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Button { move(index, -1) } label: { Image(systemName: "arrow.up") }
                                .disabled(index == 0).help("上移").accessibilityLabel("上移 \(item.name)")
                            Button { move(index, 1) } label: { Image(systemName: "arrow.down") }
                                .disabled(index == items.count - 1).help("下移").accessibilityLabel("下移 \(item.name)")
                            Button("编辑") { editing = Edit(index: index, item: item) }
                            Button("删除") {
                                var changed = items
                                changed.remove(at: index)
                                save(changed)
                            }
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            Button("添加项目…") {
                editing = Edit(index: nil, item: AppWheelItem(name: "", action: .launch(app: "", url: nil)))
            }
            Text("保存后立即生效。快捷键发送给当前正在使用的应用。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22)
        .sheet(item: $editing) { edit in
            AppWheelItemEditor(item: edit.item) { replacement in
                var changed = items
                if let index = edit.index {
                    // Do not replace a different row if an external hot reload changed the list.
                    guard changed.indices.contains(index), changed[index] == edit.item else {
                        throw WheelEditError.changed
                    }
                    changed[index] = replacement
                } else { changed.append(replacement) }
                try onSave(changed)
                error = nil
                editing = nil
            }
        }
    }

    private func save(_ changed: [AppWheelItem]) {
        do { try onSave(changed); error = nil }
        catch { self.error = "保存失败：\(error.localizedDescription)" }
    }

    private func move(_ index: Int, _ offset: Int) {
        var changed = items
        changed.swapAt(index, index + offset)
        save(changed)
    }

    private func detail(_ item: AppWheelItem) -> String {
        switch item.action {
        case .launch(let app?, _): return app
        case .launch(_, let url?): return url
        default: return item.action.displayLabel
        }
    }
}

private enum WheelEditError: LocalizedError {
    case changed
    var errorDescription: String? { "轮盘已在其他地方更新，请关闭编辑窗口后重试。" }
}

private struct AppWheelItemEditor: View {
    let onSave: (AppWheelItem) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: Kind
    @State private var value: String
    @State private var error: String?
    private enum Kind: String, CaseIterable { case app = "应用", keys = "快捷键", url = "网址" }

    init(item: AppWheelItem, onSave: @escaping (AppWheelItem) throws -> Void) {
        self.onSave = onSave
        _name = State(initialValue: item.name)
        switch item.action {
        case .launch(let app?, _): _kind = State(initialValue: .app); _value = State(initialValue: app)
        case .launch(_, let url?): _kind = State(initialValue: .url); _value = State(initialValue: url)
        case .keystroke(let keys): _kind = State(initialValue: .keys); _value = State(initialValue: keys)
        default: _kind = State(initialValue: .app); _value = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("编辑轮盘项目").font(.title2.bold())
            TextField("名称", text: $name)
            Picker("类型", selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .onChange(of: kind) { _ in value = ""; error = nil }
            switch kind {
            case .app:
                HStack {
                    TextField("应用路径或 Bundle ID", text: $value)
                    Button("选择应用…", action: chooseApplication)
                }
                if !value.isEmpty && ActionVisual.applicationURL(named: value) == nil {
                    Text("找不到此应用。可以保留项目，安装后再使用，或重新选择。")
                        .font(.caption).foregroundStyle(.orange)
                }
            case .keys:
                TextField("例如 cmd+shift+p 或 return", text: $value)
                Text("组合键使用 + 连接，执行一次后关闭轮盘。")
                    .font(.caption).foregroundStyle(.secondary)
            case .url:
                TextField("https://example.com", text: $value)
            }
            if let error = error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 510)
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "选择应用"
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        value = url.path
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    private func save() {
        let target = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let action: Action
        switch kind {
        case .app: action = .launch(app: target, url: nil)
        case .url: action = .launch(app: nil, url: target)
        case .keys:
            guard let parsed = KeyMap.parse(target), parsed.mainKey != nil else {
                error = "快捷键无效，请填写一个按键及可选的修饰键，例如 cmd+c。"
                return
            }
            action = .keystroke(keys: target)
        }
        let item = AppWheelItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), action: action)
        if let message = item.validationMessage { error = message; return }
        do { try onSave(item) }
        catch { self.error = "保存失败：\(error.localizedDescription)" }
    }
}
