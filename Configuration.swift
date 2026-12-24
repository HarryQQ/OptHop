import Foundation

enum Modifier: String, Codable, CaseIterable, Sendable {
    case control, option, shift, command
    var carbonFlag: UInt32 {
        switch self {
        case .control: 0x1000
        case .option: 0x800
        case .shift: 0x200
        case .command: 0x100
        }
    }
    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }
}

struct HotKeyChord: Hashable, Sendable {
    let keyCode: UInt32
    let modifiers: UInt32
}

struct Shortcut: Codable, Equatable, Sendable {
    let keyCode: UInt32
    let key: String
    let modifiers: [Modifier]
    var chord: HotKeyChord { HotKeyChord(keyCode: keyCode, modifiers: modifiers.reduce(0) { $0 | $1.carbonFlag }) }
    var display: String { Modifier.allCases.filter { modifiers.contains($0) }.map(\.symbol).joined() + key.uppercased() }
}

struct Binding: Codable, Equatable, Sendable {
    var shortcut: Shortcut
    var name: String?
    var bundleID: String
    var path: String?
    var enabled: Bool = true

    private enum CodingKeys: String, CodingKey { case digit, shortcut, name, bundleID, path, enabled }
    private static let digitCodes: [UInt32] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]

    init(digit: Int, name: String?, bundleID: String) {
        precondition((0...9).contains(digit))
        shortcut = Shortcut(keyCode: Self.digitCodes[digit], key: String(digit), modifiers: [.option])
        self.name = name
        self.bundleID = bundleID
        path = nil
    }

    init(shortcut: Shortcut, name: String?, bundleID: String, path: String?, enabled: Bool = true) {
        self.shortcut = shortcut
        self.name = name
        self.bundleID = bundleID
        self.path = path
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let digit = try container.decodeIfPresent(Int.self, forKey: .digit)
        let explicit = try container.decodeIfPresent(Shortcut.self, forKey: .shortcut)
        guard (digit != nil) != (explicit != nil) else {
            throw ToolError("每项绑定必须且只能指定 digit 或 shortcut 之一。")
        }
        if let digit {
            guard (0...9).contains(digit) else { throw ToolError("digit 必须为 0...9。") }
            shortcut = Shortcut(keyCode: Self.digitCodes[digit], key: String(digit), modifiers: [.option])
        } else { shortcut = explicit! }
        name = try container.decodeIfPresent(String.self, forKey: .name)
        bundleID = try container.decode(String.self, forKey: .bundleID)
        path = try container.decodeIfPresent(String.self, forKey: .path)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortcut, forKey: .shortcut)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encode(bundleID, forKey: .bundleID)
        try container.encodeIfPresent(path, forKey: .path)
        try container.encode(enabled, forKey: .enabled)
    }
}

struct Configuration: Codable, Equatable, Sendable {
    var version: Int
    var hudDelayMilliseconds: Int
    var bindings: [Binding]
    var hudEnabled: Bool = true
    var hideOnRepeat: Bool = true

    private enum CodingKeys: String, CodingKey { case version, hudDelayMilliseconds, bindings, hudEnabled, hideOnRepeat }

    init(version: Int = 2, hudDelayMilliseconds: Int = 180, bindings: [Binding] = [], hudEnabled: Bool = true, hideOnRepeat: Bool = true) {
        self.version = version
        self.hudDelayMilliseconds = hudDelayMilliseconds
        self.bindings = bindings
        self.hudEnabled = hudEnabled
        self.hideOnRepeat = hideOnRepeat
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        hudDelayMilliseconds = try c.decode(Int.self, forKey: .hudDelayMilliseconds)
        bindings = try c.decode([Binding].self, forKey: .bindings)
        hudEnabled = try c.decodeIfPresent(Bool.self, forKey: .hudEnabled) ?? true
        hideOnRepeat = try c.decodeIfPresent(Bool.self, forKey: .hideOnRepeat) ?? true
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> Configuration {
        let value: Configuration
        do {
            value = try JSONDecoder().decode(Configuration.self, from: data)
        } catch {
            throw ToolError("JSON 配置无法解析：\(error)")
        }
        guard (1...2).contains(value.version) else { throw ToolError("不支持配置版本 \(value.version)，应为 1 或 2。") }
        guard (0...2000).contains(value.hudDelayMilliseconds) else {
            throw ToolError("hudDelayMilliseconds 必须为 0...2000 毫秒。")
        }
        guard value.bindings.count <= 32 else { throw ToolError("最多可配置 32 个应用。") }
        for binding in value.bindings {
            let shortcut = binding.shortcut
            guard shortcut.keyCode <= 127 else { throw ToolError("keyCode 必须为 0...127。") }
            guard !shortcut.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, shortcut.key.count <= 8 else {
                throw ToolError("key 显示标签需要 1...8 个非空白字符。")
            }
            guard shortcut.modifiers.contains(.option), Set(shortcut.modifiers).count == shortcut.modifiers.count else {
                throw ToolError("modifiers 必须包含 option，且不能重复。")
            }
            if let path = binding.path, !path.hasPrefix("/") { throw ToolError("path 必须为绝对路径。") }
        }
        guard Set(value.bindings.filter(\.enabled).map { $0.shortcut.chord }).count == value.bindings.filter(\.enabled).count else {
            throw ToolError("物理键码和修饰键组合不能重复。")
        }
        guard value.bindings.allSatisfy({ !$0.bundleID.isEmpty && !$0.bundleID.contains(where: \.isWhitespace) }) else {
            throw ToolError("bundleID 不能为空或包含空白字符。")
        }
        return value
    }
}

struct ToolError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// 使用单调时间。一次 Option 按住期间，触发快捷键后不会重新弹出浮层。
struct OptionGesture {
    enum State: Equatable { case idle, waiting(TimeInterval), visible, suppressed }
    private(set) var state: State = .idle

    mutating func update(optionDown: Bool, supportedModifiers: Bool, now: TimeInterval, delay: TimeInterval) -> Bool {
        guard optionDown else { state = .idle; return false }
        guard supportedModifiers else { state = .suppressed; return false }
        switch state {
        case .idle:
            state = .waiting(now)
            if delay == 0 { state = .visible; return true }
            return false
        case .waiting(let since):
            if now - since >= delay { state = .visible; return true }
            return false
        case .visible:
            return true
        case .suppressed:
            return false
        }
    }

    mutating func suppressUntilRelease() { state = .suppressed }
}
