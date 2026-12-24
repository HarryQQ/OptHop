import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red: 0.36, green: 0.34, blue: 0.88)

struct EditingBinding: Identifiable {
    let id = UUID()
    let index: Int?
    let binding: Binding?
}

@MainActor
final class SettingsModel: ObservableObject {
    let loginItem = LoginItemController()
    @Published var configuration = Configuration()
    @Published var issues: [Int: String] = [:]
    @Published var message = "所有更改自动保存"
    @Published var isError = false
    @Published var paused = false
    @Published var runningApplications = Set<String>()
    @Published var recording = false
    @Published var recorderHint = "按下包含 ⌥ 的组合键，Esc 取消"
    @Published var editing: EditingBinding?
    @Published var history: [Configuration] = []
    var apply: ((Configuration) throws -> Void)?
    var suspendRecording: ((Bool) throws -> Void)?
    var setPause: ((Bool) throws -> Void)?
    var preview: (() -> Void)?
    var reveal: (() -> Void)?
    var editJSON: (() -> Void)?
    var readPrevious: (() throws -> Configuration)?
    private var monitor: Any?

    func refreshRunningApplications() {
        runningApplications = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    func report(_ error: Error) { isError = true; message = error.localizedDescription }

    @discardableResult
    func save(_ candidate: Configuration, message: String = "已保存，即刻生效", remember: Bool = true) -> Bool {
        let previous = configuration
        do {
            guard let apply else { throw ToolError("配置服务尚未就绪。") }
            try apply(candidate)
            if remember && previous != candidate {
                history.append(previous)
                if history.count > 20 { history.removeFirst() }
            }
            self.message = message
            isError = false
            return true
        } catch { report(error); return false }
    }

    func undo() {
        guard let last = history.last else { return }
        if save(last, message: "已撤销上一次修改", remember: false) { history.removeLast() }
    }

    func toggle(_ index: Int, enabled: Bool) {
        var candidate = configuration
        candidate.bindings[index].enabled = enabled
        save(candidate, message: enabled ? "快捷键已启用" : "快捷键已停用，设置已保留")
    }

    func remove(_ index: Int) {
        var candidate = configuration
        candidate.bindings.remove(at: index)
        save(candidate, message: "已移除绑定，可撤销")
    }

    func move(_ source: Int, to target: Int) {
        guard source != target, configuration.bindings.indices.contains(source), configuration.bindings.indices.contains(target) else { return }
        var candidate = configuration
        let item = candidate.bindings.remove(at: source)
        candidate.bindings.insert(item, at: target)
        save(candidate, message: "已更新浮层中的排列顺序")
    }

    func togglePause() {
        do {
            try setPause?(!paused)
            message = paused ? "快捷键与浮层已暂停" : "快捷键已恢复"
            isError = false
        } catch { report(error) }
    }

    func beginRecording(receive: @escaping (Shortcut) -> Void) {
        endRecording()
        do { try suspendRecording?(true) }
        catch { report(error); return }
        recording = true
        recorderHint = "按下包含 ⌥ 的组合键，Esc 取消"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self else { return false }
                if event.keyCode == 53 { self.endRecording(); return true }
                guard event.modifierFlags.contains(.option) else {
                    self.recorderHint = "请按住 Option，再按目标键"
                    return true
                }
                let flags = event.modifierFlags
                var modifiers: [Modifier] = [.option]
                if flags.contains(.control) { modifiers.append(.control) }
                if flags.contains(.shift) { modifiers.append(.shift) }
                if flags.contains(.command) { modifiers.append(.command) }
                let special: [UInt16: String] = [36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn"]
                let label = special[event.keyCode] ?? event.characters(byApplyingModifiers: []) ?? ""
                guard !label.isEmpty, label.count <= 8, label.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                    self.recorderHint = "这个按键暂不支持，请选择字母、数字或方向键"
                    return true
                }
                let shortcut = Shortcut(keyCode: UInt32(event.keyCode), key: label, modifiers: modifiers)
                self.endRecording()
                receive(shortcut)
                return true
            }
            return handled ? nil : event
        }
    }

    func endRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        do { try suspendRecording?(false) }
        catch { report(error) }
    }

    func exportConfiguration() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "OptHop-config.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try configuration.encoded().write(to: url, options: .atomic); message = "配置已导出"; isError = false }
        catch { report(error) }
    }

    func restorePrevious() {
        do {
            guard let readPrevious else { throw ToolError("还没有可恢复的备份。") }
            let previous = try readPrevious()
            let alert = NSAlert()
            alert.messageText = "恢复上次保存前的配置？"
            alert.informativeText = "将恢复 \(previous.bindings.count) 项应用及其行为偏好。当前配置会被保留，可再次恢复或撤销。"
            alert.addButton(withTitle: "恢复配置")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { save(previous, message: "已恢复上次保存前的配置") }
        } catch { report(error) }
    }

    func importConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let candidate = try Configuration.decode(Data(contentsOf: url))
            let alert = NSAlert()
            alert.messageText = "导入 \(candidate.bindings.count) 项应用配置？"
            alert.informativeText = "将替换当前列表和行为偏好。导入后可以撤销；旧配置也会自动备份。"
            alert.addButton(withTitle: "导入配置")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { save(candidate, message: "已导入配置，可撤销") }
        } catch { report(error) }
    }
}

enum SettingsWindowLayout {
    static func fittedFrame(_ saved: NSRect, on visible: NSRect) -> NSRect {
        let area = visible.insetBy(dx: min(40, visible.width * 0.04), dy: min(40, visible.height * 0.04))
        let minimum = NSSize(width: min(820, area.width), height: min(560, area.height))
        let invalid = !saved.width.isFinite || !saved.height.isFinite || saved.height > visible.height * 0.85 || saved.height < minimum.height
        var frame = saved
        if invalid {
            frame.size = NSSize(width: min(940, area.width), height: min(700, visible.height * 0.8))
            frame.origin = NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2)
        }
        frame.size.width = min(max(frame.width, minimum.width), area.width)
        frame.size.height = min(max(frame.height, minimum.height), area.height)
        frame.origin.x = frame.origin.x.isFinite ? min(max(frame.minX, area.minX), area.maxX - frame.width) : area.minX
        frame.origin.y = frame.origin.y.isFinite ? min(max(frame.minY, area.minY), area.maxY - frame.height) : area.minY
        return frame
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "OptHop 设置"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        let content = NSHostingView(rootView: SettingsView(model: model))
        // 窗口由 AppKit 管理大小，列表内容在 ScrollView 内滚动，不反向撑大窗口。
        content.sizingOptions = []
        window.contentView = content
        window.delegate = self
        window.setFrame(NSRect(x: 0, y: 0, width: 940, height: 700), display: false)
        window.center()
        window.setFrameAutosaveName("OptHop.Settings")
        fitOnScreen()
    }

    private func fitOnScreen() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        window.minSize = NSSize(width: min(820, visible.width * 0.92), height: min(560, visible.height * 0.92))
        window.setFrame(SettingsWindowLayout.fittedFrame(window.frame, on: visible), display: false)
        window.saveFrame(usingName: "OptHop.Settings")
    }

    func show() {
        model.refreshRunningApplications()
        model.loginItem.refresh()
        fitOnScreen()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        FileHandle.standardOutput.write(Data("设置窗口已打开：\(Int(window.frame.width)) × \(Int(window.frame.height))\n".utf8))
    }
    func windowWillClose(_ notification: Notification) {
        model.endRecording()
        FileHandle.standardOutput.write(Data("设置窗口已关闭，后台继续运行。\n".utf8))
    }
    func windowDidResignKey(_ notification: Notification) { model.endRecording() }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var section = 0
    @State private var search = ""
    @State private var dragging: Int?
    @State private var dropTarget: Int?
    @State private var hovering: Int?

    private var visibleIndices: [Int] {
        model.configuration.bindings.indices.filter { i in
            let entry = model.configuration.bindings[i]
            return search.isEmpty || (entry.name ?? entry.bundleID).localizedCaseInsensitiveContains(search) || entry.shortcut.display.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if section == 0 { applications }
                    else if section == 1 { behavior }
                    else { backup }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: model.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(model.isError ? Color.orange : Color.green)
                    Text(model.message).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button("撤销", action: model.undo).disabled(model.history.isEmpty).font(.system(size: 11))
                }.padding(16)
            }.background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .sheet(item: $model.editing) { draft in BindingEditor(model: model, draft: draft) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("⌥").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(accent.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("OptHop").font(.system(size: 13, weight: .semibold))
                    Text("让切换成为习惯").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(.bottom, 28)
            navigation("应用与快捷键", icon: "square.grid.2x2", index: 0)
            navigation("切换与浮层", icon: "slider.horizontal.3", index: 1)
            navigation("备份与高级", icon: "archivebox", index: 2)
            Spacer()
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Circle().fill(model.paused ? Color.orange : Color.green).frame(width: 6, height: 6)
                    Text(model.paused ? "已暂停" : "正在运行").font(.system(size: 11, weight: .medium))
                    Spacer()
                    Button(model.paused ? "恢复" : "暂停", action: model.togglePause).buttonStyle(.plain).foregroundStyle(accent).font(.system(size: 11))
                }
                Text("按住 ⌥，看见你的应用").font(.system(size: 10)).foregroundStyle(.secondary)
            }.padding(12).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            Text("VERSION \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版")").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.tertiary).padding(.top, 12)
        }.padding(.horizontal, 18).padding(.top, 48).padding(.bottom, 20)
            .frame(width: 202).background(.regularMaterial)
    }

    private func navigation(_ title: String, icon: String, index: Int) -> some View {
        Button { section = index } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).frame(width: 18)
                Text(title).font(.system(size: 12, weight: section == index ? .semibold : .regular))
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.vertical, 11)
                .foregroundStyle(section == index ? accent : Color.primary.opacity(0.8))
                .background(section == index ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    private func heading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 26, weight: .bold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
        }.padding(.top, 46).padding(.bottom, 25)
    }

    private var applications: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                heading("你的应用，随手可达", subtitle: "点击键位修改快捷键，拖动列表调整浮层顺序。")
                Spacer()
                Button { model.editing = EditingBinding(index: nil, binding: nil) } label: { Label("添加应用", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.configuration.bindings.count >= 32)
            }
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索应用或快捷键", text: $search).textFieldStyle(.plain)
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
                }.padding(9).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8)).frame(maxWidth: 280)
                Spacer()
                Text("\(model.configuration.bindings.filter(\.enabled).count) 已启用 / \(model.configuration.bindings.count) 项")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(.bottom, 15)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(visibleIndices, id: \.self) { index in
                        row(index)
                            .contentShape(Rectangle())
                            .overlay(alignment: .top) {
                                if dropTarget == index { Rectangle().fill(accent).frame(height: 2) }
                            }
                            .onHover { hovering = $0 ? index : nil }
                            .onDrag {
                                dragging = index
                                return NSItemProvider(object: "opthop-row" as NSString)
                            }
                            .onDrop(of: [.text], delegate: BindingDrop(target: index, dragging: $dragging, dropTarget: $dropTarget, model: model, allowed: search.isEmpty))
                    }
                }.background(Color(nsColor: .separatorColor).opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                if visibleIndices.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: search.isEmpty ? "square.stack.3d.up" : "magnifyingglass").font(.system(size: 30)).foregroundStyle(.tertiary)
                        Text(search.isEmpty ? "从你最常用的应用开始" : "没有找到匹配的应用").font(.headline)
                        Text(search.isEmpty ? "添加一个应用，为它按下专属快捷键。" : "试试其他名称或清空搜索。 ").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.top, 75)
                }
            }
            HStack {
                Image(systemName: "info.circle")
                Text("快捷键包含 ⌥；支持与 ⇧、⌃、⌘ 组合使用。")
                Spacer()
                Button("预览浮层") { model.preview?() }.buttonStyle(.plain).foregroundStyle(accent).disabled(model.paused)
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.vertical, 14)
        }.padding(.horizontal, 28)
    }

    private func row(_ index: Int) -> some View {
        let entry = model.configuration.bindings[index]
        let url = entry.path.map { URL(fileURLWithPath: $0) } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID)
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary).help("拖动调整顺序")
            AppIcon(url: url, size: 34).opacity(entry.enabled ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name ?? url.map { FileManager.default.displayName(atPath: $0.path) } ?? entry.bundleID)
                    .font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let issue = model.issues[index] {
                    Text(issue).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(1)
                } else {
                    Text(entry.enabled ? (model.runningApplications.contains(entry.bundleID) ? "运行中" : "未运行 · 按键启动") : "已停用 · 保留配置").font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Button { model.editing = EditingBinding(index: index, binding: entry) } label: {
                Text(entry.shortcut.display).font(.system(size: 12, weight: .medium, design: .monospaced))
                    .frame(minWidth: 62).padding(.vertical, 7).padding(.horizontal, 6)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.06)))
            }.buttonStyle(.plain).help("修改 \(entry.name ?? entry.bundleID) 的快捷键")
            Toggle("启用 \(entry.name ?? entry.bundleID)", isOn: SwiftUI.Binding(get: { entry.enabled }, set: { model.toggle(index, enabled: $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            Menu {
                Button("编辑应用与快捷键…") { model.editing = EditingBinding(index: index, binding: entry) }
                if let url { Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                Divider()
                Button("上移") { model.move(index, to: index - 1) }.disabled(index == 0)
                Button("下移") { model.move(index, to: index + 1) }.disabled(index == model.configuration.bindings.count - 1)
                Divider()
                Button("移除绑定", role: .destructive) { model.remove(index) }
            } label: { Image(systemName: "ellipsis").frame(width: 16) }.menuStyle(.borderlessButton).fixedSize().help("更多操作")
        } .padding(.horizontal, 15).padding(.vertical, 11)
            .background(hovering == index ? accent.opacity(0.045) : Color(nsColor: .controlBackgroundColor))
    }

    private var behavior: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            heading("恰到好处的提示", subtitle: "让快捷键保持直接，让浮层在需要时出现。")
            VStack(alignment: .leading, spacing: 22) {
                LoginItemPreference(controller: model.loginItem)
                Divider()
                Toggle(isOn: SwiftUI.Binding(get: { model.configuration.hudEnabled }, set: { value in var c = model.configuration; c.hudEnabled = value; model.save(c) })) {
                    preferenceLabel("按住 Option 显示浮层", "松开收起；选择应用后立即收起。").frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch).accessibilityLabel("按住 Option 显示浮层")
                Divider()
                VStack(alignment: .leading, spacing: 14) {
                    HStack { preferenceLabel("出现延迟", "稍等片刻再显示，减少日常输入时的打扰。"); Spacer(); Text("\(model.configuration.hudDelayMilliseconds) ms").font(.system(.body, design: .monospaced)).foregroundStyle(accent) }
                    DelayControl(model: model)
                    HStack { Text("立即"); Spacer(); Text("2 秒") }.font(.caption2).foregroundStyle(.secondary)
                }.disabled(!model.configuration.hudEnabled)
                Divider()
                Toggle(isOn: SwiftUI.Binding(get: { model.configuration.hideOnRepeat }, set: { value in var c = model.configuration; c.hideOnRepeat = value; model.save(c) })) {
                    preferenceLabel("再次按下时隐藏当前应用", "关闭后，对当前应用重复按键将保持前台显示。").frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.switch).accessibilityLabel("再次按下时隐藏当前应用")
            }.padding(24).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            Button { model.preview?() } label: { Label("预览当前浮层", systemImage: "rectangle.on.rectangle") }.controlSize(.large).disabled(model.paused)
        }.padding(.horizontal, 32)
        }
    }

    private var backup: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("配置随身，修改有底", subtitle: "管理备份与迁移；日常设置无需编辑文件。")
            VStack(alignment: .leading, spacing: 18) {
                preferenceLabel("导入与导出", "导出应用列表、快捷键和行为偏好。导入前会确认替换范围。")
                HStack { Button("导出配置…", action: model.exportConfiguration); Button("导入配置…", action: model.importConfiguration) }.controlSize(.large)
                Divider()
                preferenceLabel("自动备份与撤销", "每次保存前备份上一份有效配置。本次运行保留最近 20 次修改供撤销。")
                HStack {
                    Button("撤销上一次修改", action: model.undo).disabled(model.history.isEmpty)
                    Button("恢复上次保存前的配置…", action: model.restorePrevious)
                }
                Divider()
                preferenceLabel("高级配置", "手动编辑后自动重载；无效内容不会覆盖正在使用的配置。")
                HStack {
                    Button("显示配置文件") { model.reveal?() }
                    Button("编辑 JSON…") { model.editJSON?() }
                }
            }.padding(24).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            Text("配置只保存在这台 Mac 上，不会上传。导入配置不会修改来源应用的数据。")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
        }.padding(.horizontal, 32)
    }

    private func preferenceLabel(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .medium))
            Text(description).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DelayControl: View {
    @ObservedObject var model: SettingsModel
    @State private var value = 180.0
    var body: some View {
        Slider(value: $value, in: 0...2000, step: 10) { editing in
            if !editing { var c = model.configuration; c.hudDelayMilliseconds = Int(value); model.save(c) }
        }.onAppear { value = Double(model.configuration.hudDelayMilliseconds) }
            .onChange(of: model.configuration.hudDelayMilliseconds) { _, updated in value = Double(updated) }
            .accessibilityLabel("浮层出现延迟")
    }
}

private struct AppIcon: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        Image(nsImage: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(named: NSImage.applicationIconName)!)
            .resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
    }
}

private struct BindingDrop: DropDelegate {
    let target: Int
    @SwiftUI.Binding var dragging: Int?
    @SwiftUI.Binding var dropTarget: Int?
    let model: SettingsModel
    let allowed: Bool
    func validateDrop(info: DropInfo) -> Bool { allowed && dragging != nil }
    func dropEntered(info: DropInfo) { if allowed { dropTarget = target } }
    func dropExited(info: DropInfo) { if dropTarget == target { dropTarget = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard allowed, let source = dragging else { return false }
        model.move(source, to: target)
        dragging = nil
        dropTarget = nil
        return true
    }
}

private struct InstalledApp: Identifiable {
    let url: URL
    let bundleID: String
    let name: String
    var id: String { url.path }

    static func catalog() -> [InstalledApp] {
        var found: [String: InstalledApp] = [:]
        let roots = ["/Applications", NSHomeDirectory() + "/Applications", "/System/Applications"]
        for root in roots {
            guard let walk = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walk where url.pathExtension == "app" {
                if let id = Bundle(url: url)?.bundleIdentifier {
                    found[url.path] = InstalledApp(url: url, bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
                }
            }
        }
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        found[finder.path] = InstalledApp(url: finder, bundleID: "com.apple.finder", name: "Finder")
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct BindingEditor: View {
    @ObservedObject var model: SettingsModel
    let draft: EditingBinding
    @Environment(\.dismiss) private var dismiss
    @State private var selected: InstalledApp?
    @State private var shortcut: Shortcut?
    @State private var search = ""
    @State private var catalog: [InstalledApp] = []
    @State private var choosingApp = false
    @State private var error: String?

    private var conflict: Int? {
        guard let shortcut, draft.binding?.enabled != false else { return nil }
        return model.configuration.bindings.indices.first { $0 != draft.index && model.configuration.bindings[$0].enabled && model.configuration.bindings[$0].shortcut.chord == shortcut.chord }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(draft.index == nil ? "添加应用" : "编辑快捷键").font(.system(size: 23, weight: .bold))
                    Text("选一个应用，为它留一个顺手的位置。").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let selected, !choosingApp {
                HStack(spacing: 14) {
                    AppIcon(url: selected.url, size: 48)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(selected.name).font(.headline)
                        Text(selected.url.path).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                    }
                    Spacer()
                    Button("更换…") { model.endRecording(); choosingApp = true }
                }.padding(18).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: 10) {
                    TextField("搜索本机应用", text: $search).textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(catalog.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { app in
                                Button { selected = app; choosingApp = false; error = nil } label: {
                                    HStack(spacing: 10) {
                                        AppIcon(url: app.url, size: 27)
                                        Text(app.name).font(.system(size: 12))
                                        Spacer()
                                        Text(app.url.deletingLastPathComponent().path).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1)
                                    }.padding(8).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height: 175)
                    HStack { Text("也可以拖入 .app 文件").font(.caption).foregroundStyle(.secondary); Spacer(); Button("从文件选择…", action: browse) }
                }.padding(14).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("快捷键").font(.system(size: 12, weight: .medium))
                Button {
                    if model.recording { model.endRecording() }
                    else { model.beginRecording { shortcut = $0; error = nil } }
                } label: {
                    HStack {
                        Image(systemName: "keyboard").foregroundStyle(model.recording ? accent : .secondary)
                        Spacer()
                        Text(model.recording ? "等待按键…" : shortcut?.display ?? "点击录入快捷键")
                            .font(.system(size: 18, weight: .medium, design: .monospaced))
                        Spacer()
                        Image(systemName: "record.circle").foregroundStyle(model.recording ? accent : .secondary)
                    }.padding(18).background(accent.opacity(model.recording ? 0.09 : 0.035), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(model.recording ? accent : Color.primary.opacity(0.1)))
                }.buttonStyle(.plain).disabled(selected == nil || choosingApp)
                Text(model.recording ? model.recorderHint : "包含 Option（⌥），可同时使用 Shift、Control 或 Command。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let conflict {
                Label("\(shortcut!.display) 已用于 \(model.configuration.bindings[conflict].name ?? "另一应用")。可重新录入，或停用原绑定。", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                Text("保存后立即生效").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button("取消") { model.endRecording(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(conflict == nil ? "完成" : "停用原绑定并保存") { commit() }
                    .buttonStyle(.borderedProminent).disabled(selected == nil || shortcut == nil || model.recording || choosingApp)
            }
        }.padding(28).frame(width: 500).tint(accent)
            .onAppear {
                catalog = InstalledApp.catalog()
                if let binding = draft.binding {
                    let url = binding.path.map { URL(fileURLWithPath: $0) } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: binding.bundleID)
                    if let url { selected = InstalledApp(url: url, bundleID: binding.bundleID, name: binding.name ?? FileManager.default.displayName(atPath: url.path)) }
                    shortcut = binding.shortcut
                }
            }
            .onDisappear { model.endRecording() }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in selectURL(url) }
                }
                return true
            }
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { selectURL(url) }
    }

    private func selectURL(_ url: URL) {
        guard url.pathExtension == "app", let bundleID = Bundle(url: url)?.bundleIdentifier else { error = "请选择有效的 macOS 应用（.app）。"; return }
        selected = InstalledApp(url: url, bundleID: bundleID, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
        choosingApp = false
        error = nil
    }

    private func commit() {
        guard let selected, let shortcut else { return }
        model.endRecording()
        // 编辑期间如果外部配置发生变化，要求重新打开，避免按过期下标覆盖其他应用。
        if let index = draft.index {
            guard model.configuration.bindings.indices.contains(index), model.configuration.bindings[index] == draft.binding else { error = "此绑定已在其他位置更改，请关闭后重新编辑。"; return }
        }
        var candidate = model.configuration
        if let conflict { candidate.bindings[conflict].enabled = false }
        let binding = Binding(shortcut: shortcut, name: selected.name, bundleID: selected.bundleID, path: selected.url.path, enabled: draft.binding?.enabled ?? true)
        if let index = draft.index { candidate.bindings[index] = binding }
        else { candidate.bindings.append(binding) }
        if model.save(candidate) { dismiss() } else { error = model.message }
    }
}
