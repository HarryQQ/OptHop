import AppKit
import Carbon

@MainActor
final class HotKeys {
    private let signature: OSType = 0x53575443 // "SWTC"
    private struct Registration { let id: UInt32; let reference: EventHotKeyRef }
    private var references: [HotKeyChord: Registration] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?
    var onPress: ((HotKeyChord) -> Void)?

    func replace(with shortcuts: [Shortcut]) throws {
        if handler == nil { try installHandler() }
        let chords = Set(shortcuts.map(\.chord))
        var added: [HotKeyChord: Registration] = [:]
        do {
            for shortcut in shortcuts where references[shortcut.chord] == nil {
                guard nextID < UInt32.max else { throw ToolError("热键 ID 已用尽，请重启应用。") }
                let id = nextID
                nextID += 1
                var reference: EventHotKeyRef?
                let status = RegisterEventHotKey(
                    shortcut.keyCode, shortcut.chord.modifiers,
                    EventHotKeyID(signature: signature, id: id),
                    GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &reference
                )
                guard status == noErr, let reference else {
                    throw ToolError("\(shortcut.display) 注册失败（OSStatus \(status)）。请退出其他切换器实例或调整绑定。")
                }
                added[shortcut.chord] = Registration(id: id, reference: reference)
            }
        } catch {
            for registration in added.values { UnregisterEventHotKey(registration.reference) }
            throw error // 旧注册仍有效，不会丢掉正在使用的热键。
        }
        for chord in Set(references.keys).subtracting(chords) {
            if let registration = references.removeValue(forKey: chord) { UnregisterEventHotKey(registration.reference) }
        }
        references.merge(added) { old, _ in old }
    }

    private func installHandler() throws {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                return MainActor.assumeIsolated {
                    Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue().handle(event)
                }
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard status == noErr else { throw ToolError("安装热键处理器失败：\(status)") }
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr else { return status }
        guard id.signature == signature, let entry = references.first(where: { $0.value.id == id.id }) else {
            return OSStatus(eventNotHandledErr)
        }
        onPress?(entry.key)
        return noErr
    }

    func stop() {
        for registration in references.values { UnregisterEventHotKey(registration.reference) }
        references.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
