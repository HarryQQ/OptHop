import Foundation

@main
struct CoreTests {
    static func main() throws {
        let valid = #"{"version":1,"hudDelayMilliseconds":180,"bindings":[{"digit":1,"bundleID":"com.apple.finder"}]}"#
        let configuration = try Configuration.decode(Data(valid.utf8))
        precondition(configuration.bindings.first?.name == nil)
        let invalid = [
            valid.replacingOccurrences(of: "\"version\":1", with: "\"version\":3"),
            valid.replacingOccurrences(of: "180", with: "-1"),
            valid.replacingOccurrences(of: "180", with: "2001"),
            valid.replacingOccurrences(of: "\"digit\":1", with: "\"digit\":10"),
            valid.replacingOccurrences(of: "com.apple.finder", with: " "),
            #"{"version":1,"hudDelayMilliseconds":0,"bindings":[{"digit":1,"bundleID":"a"},{"digit":1,"bundleID":"b"}]}"#,
            "{", valid.replacingOccurrences(of: "180", with: "\"180\"")
        ]
        for text in invalid {
            do { _ = try Configuration.decode(Data(text.utf8)); fatalError("错误配置被接受：\(text)") }
            catch is ToolError { }
        }

        let mixed = #"{"version":2,"hudDelayMilliseconds":180,"bindings":[{"shortcut":{"keyCode":1,"key":"s","modifiers":["option"]},"bundleID":"a"},{"shortcut":{"keyCode":1,"key":"s","modifiers":["control","option"]},"bundleID":"b"}]}"#
        let mixedValue = try Configuration.decode(Data(mixed.utf8))
        precondition(mixedValue.bindings[0].shortcut.chord.modifiers == 0x800)
        precondition(mixedValue.bindings[1].shortcut.chord.modifiers == 0x1800)
        precondition(mixedValue.bindings[1].shortcut.display == "⌃⌥S")
        let badShortcuts = [
            mixed.replacingOccurrences(of: "[\"control\",\"option\"]", with: "[\"option\"]"),
            mixed.replacingOccurrences(of: "[\"control\",\"option\"]", with: "[\"control\"]"),
            mixed.replacingOccurrences(of: "[\"control\",\"option\"]", with: "[\"option\",\"option\"]"),
            mixed.replacingOccurrences(of: "\"keyCode\":1", with: "\"keyCode\":128"),
            mixed.replacingOccurrences(of: "\"keyCode\":1", with: "\"keyCode\":-1"),
            mixed.replacingOccurrences(of: "\"key\":\"s\"", with: "\"key\":\"\"")
        ]
        for text in badShortcuts {
            do { _ = try Configuration.decode(Data(text.utf8)); fatalError("错误组合键被接受") }
            catch is ToolError { }
        }
        let reordered = mixed.replacingOccurrences(of: "[\"option\"]", with: "[\"option\",\"control\"]")
        do { _ = try Configuration.decode(Data(reordered.utf8)); fatalError("不同排列的重复组合键被接受") }
        catch is ToolError { }
        let roundTrip = try Configuration.decode(JSONEncoder().encode(mixedValue))
        precondition(roundTrip == mixedValue)

        // 可视化管理支持空列表、停用、偏好默认值，以及旧配置无损读取。
        precondition(configuration.hudEnabled && configuration.hideOnRepeat)
        precondition(configuration.bindings[0].enabled)
        let empty = try Configuration.decode(Data(#"{"version":2,"hudDelayMilliseconds":180,"bindings":[]}"#.utf8))
        precondition(empty.bindings.isEmpty)
        var disabledDuplicate = mixedValue
        disabledDuplicate.bindings[1].shortcut = disabledDuplicate.bindings[0].shortcut
        disabledDuplicate.bindings[1].enabled = false
        disabledDuplicate.hudEnabled = false
        disabledDuplicate.hideOnRepeat = false
        let disabledRoundTrip = try Configuration.decode(disabledDuplicate.encoded())
        precondition(disabledRoundTrip == disabledDuplicate)
        disabledDuplicate.bindings[1].enabled = true
        do { _ = try Configuration.decode(disabledDuplicate.encoded()); fatalError("启用重复键不应成功") }
        catch is ToolError { }
        var tooMany = empty
        tooMany.bindings = Array(repeating: configuration.bindings[0], count: 33)
        do { _ = try Configuration.decode(tooMany.encoded()); fatalError("超过 32 项不应成功") }
        catch is ToolError { }

        var gesture = OptionGesture()
        precondition(!gesture.update(optionDown: true, supportedModifiers: true, now: 0, delay: 0.18))
        precondition(!gesture.update(optionDown: false, supportedModifiers: false, now: 0.1, delay: 0.18))
        precondition(!gesture.update(optionDown: true, supportedModifiers: true, now: 1, delay: 0.18))
        precondition(gesture.update(optionDown: true, supportedModifiers: true, now: 1.2, delay: 0.18))
        gesture.suppressUntilRelease()
        precondition(!gesture.update(optionDown: true, supportedModifiers: true, now: 3, delay: 0.18))
        precondition(!gesture.update(optionDown: false, supportedModifiers: false, now: 4, delay: 0.18))
        precondition(gesture.update(optionDown: true, supportedModifiers: true, now: 5, delay: 0))
        precondition(!gesture.update(optionDown: true, supportedModifiers: false, now: 6, delay: 0))
        precondition(!gesture.update(optionDown: true, supportedModifiers: true, now: 7, delay: 0))
        precondition(!gesture.update(optionDown: false, supportedModifiers: false, now: 8, delay: 0))
        precondition(gesture.update(optionDown: true, supportedModifiers: true, now: 9, delay: 0))
        precondition(!gesture.update(optionDown: false, supportedModifiers: false, now: 10, delay: 0))
        print("通过：有效/无效 JSON，短按、延迟显示、松开收起、选择后抑制、其他修饰键抑制及重新按下。")
    }
}
