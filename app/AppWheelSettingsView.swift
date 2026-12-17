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
            Text(tr("Wheel")).font(.title2.bold())
            Text(tr("Touch the ring to select, press the center to open, or press Back to cancel."))
                .foregroundStyle(.secondary)
            Text(tr("Items run clockwise from the top. We recommend up to eight."))
                .font(.caption).foregroundStyle(.secondary)
            if let error = error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if items.isEmpty {
                Text(tr("Add an app, shortcut or website to the wheel."))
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
                                    Text(tr("App not found. Choose another app.")).font(.caption).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            Button { move(index, -1) } label: { Image(systemName: "arrow.up") }
                                .disabled(index == 0).help(tr("Move up")).accessibilityLabel("上移 \(item.name)")
                            Button { move(index, 1) } label: { Image(systemName: "arrow.down") }
                                .disabled(index == items.count - 1).help(tr("Move down")).accessibilityLabel("下移 \(item.name)")
                            Button(tr("Edit")) { editing = Edit(index: index, item: item) }
                            Button(tr("Delete")) {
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
            Button(tr("Add item…")) {
                editing = Edit(index: nil, item: AppWheelItem(name: "", action: .launch(app: "", url: nil)))
            }
            Text(tr("Changes apply immediately. Shortcuts go to the active app."))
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
        catch { self.error = rf("Save failed: ", "保存失败：") + error.localizedDescription }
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
    var errorDescription: String? { rf("The wheel changed. Reopen the editor.", "轮盘已在其他地方更新，请关闭编辑窗口后重试。") }
}

private struct AppWheelItemEditor: View {
    let onSave: (AppWheelItem) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: Kind
    @State private var value: String
    @State private var error: String?
    private enum Kind: String, CaseIterable { case app = "Application", keys = "Keyboard shortcut", url = "Website" }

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
            Text(tr("Edit wheel item")).font(.title2.bold())
            TextField(tr("Name"), text: $name)
            Picker(tr("Type"), selection: $kind) {
                ForEach(Kind.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
            }
            .onChange(of: kind) { _ in value = ""; error = nil }
            switch kind {
            case .app:
                HStack {
                    TextField(tr("App path or bundle ID"), text: $value)
                    Button(tr("Choose app…"), action: chooseApplication)
                }
                if !value.isEmpty && ActionVisual.applicationURL(named: value) == nil {
                    Text(tr("App not found. Install it later or choose another app."))
                        .font(.caption).foregroundStyle(.orange)
                }
            case .keys:
                TextField(tr("Example: cmd+shift+p or return"), text: $value)
                Text(tr("Join keys with +. The wheel closes after running the shortcut."))
                    .font(.caption).foregroundStyle(.secondary)
            case .url:
                TextField("https://example.com", text: $value)
            }
            if let error = error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save"), action: save).keyboardShortcut(.defaultAction)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(24).frame(width: 510)
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = tr("Choose app")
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
                error = rf("Use a key with optional modifiers, such as cmd+c.", "请输入有效快捷键，例如 cmd+c。")
                return
            }
            action = .keystroke(keys: target)
        }
        let item = AppWheelItem(name: name.trimmingCharacters(in: .whitespacesAndNewlines), action: action)
        if let message = item.validationMessage { error = message; return }
        do { try onSave(item) }
        catch { self.error = rf("Save failed: ", "保存失败：") + error.localizedDescription }
    }
}
