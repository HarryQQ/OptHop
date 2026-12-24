import AppKit

@main
struct SettingsTests {
    @MainActor static func main() throws {
        let model = SettingsModel()
        let first = Binding(digit: 1, name: "Finder", bundleID: "com.apple.finder")
        let second = Binding(digit: 2, name: "Safari", bundleID: "com.apple.Safari")
        model.configuration = Configuration(bindings: [first, second])
        model.apply = { candidate in model.configuration = try Configuration.decode(candidate.encoded()) }
        model.move(0, to: 1)
        precondition(model.configuration.bindings == [second, first])
        model.undo()
        precondition(model.configuration.bindings == [first, second] && model.history.isEmpty)
        model.toggle(0, enabled: false)
        precondition(!model.configuration.bindings[0].enabled)
        model.undo()
        precondition(model.configuration.bindings[0].enabled)
        model.remove(0)
        model.remove(0)
        precondition(model.configuration.bindings.isEmpty)
        model.undo()
        model.undo()
        precondition(model.configuration.bindings == [first, second])
        let old = model.configuration
        model.apply = { _ in throw ToolError("模拟保存失败") }
        model.remove(0)
        precondition(model.configuration == old && model.history.isEmpty && model.isError)
        model.apply = { candidate in model.configuration = try Configuration.decode(candidate.encoded()) }
        for i in 0..<25 {
            var next = model.configuration
            next.hudDelayMilliseconds = 100 + i
            model.save(next)
        }
        precondition(model.history.count == 20)
        let screen = NSRect(x: 0, y: 0, width: 1920, height: 1050)
        let oversized = SettingsWindowLayout.fittedFrame(NSRect(x: 551, y: -1059, width: 724, height: 2109), on: screen)
        precondition(oversized.size == NSSize(width: 940, height: 700))
        precondition(screen.contains(oversized))
        let normal = NSRect(x: 300, y: 150, width: 900, height: 650)
        precondition(SettingsWindowLayout.fittedFrame(normal, on: screen) == normal)
        let smallScreen = NSRect(x: -1024, y: 0, width: 1024, height: 640)
        let compact = SettingsWindowLayout.fittedFrame(oversized, on: smallScreen)
        precondition(smallScreen.contains(compact) && compact.height < smallScreen.height)
        print("通过：排序、启停、删除至空列表、撤销、失败不产生历史、撤销历史上限。")
        print("通过：越界窗口恢复到 940×700，保留正常尺寸，小屏幕保留边距。")
    }
}
