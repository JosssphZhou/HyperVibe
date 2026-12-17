import Foundation

/// A named, single-shot action. Legacy application strings decode to the same model.
public struct AppWheelItem: Codable, Equatable, ExpressibleByStringLiteral {
    public var name: String
    public var action: Action

    public init(name: String, action: Action) {
        self.name = name
        self.action = action
    }

    public init(stringLiteral value: String) {
        self.init(name: value, action: .launch(app: value, url: nil))
    }

    private enum CodingKeys: String, CodingKey { case name, action }

    public init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode(String.self) {
            self.init(stringLiteral: legacy)
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(name: try c.decode(String.self, forKey: .name),
                      action: try c.decode(Action.self, forKey: .action))
        }
    }

    public var validationMessage: String? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "请输入项目名称。"
        }
        switch action {
        case .keystroke(let keys):
            return keys.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请输入快捷键。" : nil
        case .launch(let app?, nil):
            return app.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "请选择应用。" : nil
        case .launch(nil, let address?):
            guard let url = URL(string: address),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  let host = url.host, !host.isEmpty else { return "请输入完整的 http 或 https 网址。" }
            return nil
        default:
            return "轮盘仅支持应用、快捷键和网址，不支持需要持续按住的动作。"
        }
    }
}
