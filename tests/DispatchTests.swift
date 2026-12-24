import AppKit
import Carbon

@main
struct DispatchTests {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let hotKeys = HotKeys()
        defer { hotKeys.stop() }
        let first = Shortcut(keyCode: 16, key: "y", modifiers: [.option, .shift])
        let second = Shortcut(keyCode: 16, key: "y", modifiers: [.option, .control])
        let third = Shortcut(keyCode: 17, key: "t", modifiers: [.option, .shift, .control])
        var observed: [HotKeyChord] = []
        hotKeys.onPress = { observed.append($0) }
        try hotKeys.replace(with: [first, second])

        // 只向本进程发送 Carbon 测试事件，不生成系统按键，不启动应用。
        func send(_ id: UInt32) -> OSStatus {
            var event: EventRef?
            precondition(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
            defer { ReleaseEvent(event!) }
            var hotKeyID = EventHotKeyID(signature: 0x53575443, id: id)
            precondition(SetEventParameter(event!, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotKeyID) == noErr)
            return SendEventToEventTarget(event!, GetEventDispatcherTarget())
        }
        precondition(send(1) == noErr && send(2) == noErr)
        precondition(observed == [first.chord, second.chord])
        try hotKeys.replace(with: [second, third])
        precondition(send(1) == eventNotHandledErr)
        precondition(send(2) == noErr && send(3) == noErr)
        precondition(observed == [first.chord, second.chord, second.chord, third.chord])
        print("通过：同物理键不同修饰键独立分发；重载保留 ID，注销旧 ID，新增 ID 正确分发。")
    }
}
