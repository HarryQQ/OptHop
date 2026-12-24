import AppKit
import Carbon

func logError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

struct LaunchOptions {
    var configurationURL: URL?
    var checkOnly = false
    var showSettings = false

    init(arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--check": checkOnly = true
            case "--settings": showSettings = true
            case "--config":
                index += 1
                guard index < arguments.count else { throw ToolError("--config 后需要配置文件路径。") }
                configurationURL = URL(fileURLWithPath: (arguments[index] as NSString).expandingTildeInPath)
            default: throw ToolError("未知参数：\(arguments[index])。支持 --config 路径、--check 和 --settings。")
            }
            index += 1
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private let hotKeys = HotKeys()
    private let hud = HUD()
    private let settings = SettingsModel()
    private var settingsWindow: SettingsWindow?
    private var paused = false
    private var recording = false
    private var pendingRecordingResume = false
    private var firstRun = false
    private var configuration: Configuration?
    private var resolved: [ResolvedBinding] = []
    private var configurationURL: URL!
    private var lastAttemptedData: Data?
    private var configurationError: String?
    private var statusItem: NSStatusItem?
    private var modifierTimer: Timer?
    private var configurationTimer: Timer?
    private var gesture = OptionGesture()
    private var previewUntil: TimeInterval = 0
    private var opening: Set<String> = []

    init(options: LaunchOptions) { self.options = options }

    func applicationDidFinishLaunching(_ notification: Notification) {
        hotKeys.onPress = { [weak self] chord in self?.select(chord) }
        settings.apply = { [weak self] candidate in
            guard let self else { throw ToolError("应用已退出。") }
            try self.saveConfiguration(candidate)
        }
        settings.suspendRecording = { [weak self] active in try self?.setRecording(active) }
        settings.setPause = { [weak self] active in try self?.setPaused(active) }
        settings.preview = { [weak self] in self?.previewHUD() }
        settings.reveal = { [weak self] in self?.revealConfiguration() }
        settings.editJSON = { [weak self] in self?.editConfiguration() }
        settings.readPrevious = { [weak self] in
            guard let url = self?.configurationURL?.deletingLastPathComponent().appendingPathComponent("config.previous.json"),
                  let data = try? Data(contentsOf: url) else { throw ToolError("还没有备份。首次修改并保存后会自动生成。") }
            return try Configuration.decode(data)
        }
        if !options.checkOnly {
            if options.configurationURL == nil { settings.loginItem.enableByDefaultIfNeeded() }
            configureApplicationMenu()
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            updateMenu()
        }
        do {
            configurationURL = try prepareConfiguration()
            try reloadConfiguration(force: true)
        } catch {
            setConfigurationError(error.localizedDescription)
            if options.checkOnly { hotKeys.stop(); exit(EXIT_FAILURE) }
        }
        if options.checkOnly {
            hotKeys.stop()
            print("JSON 校验及 \(resolved.count) 个快捷键注册成功，已全部释放。")
            NSApp.terminate(nil)
            return
        }
        modifierTimer = makeTimer(interval: 1.0 / 30.0) { [weak self] in self?.pollModifiers() }
        configurationTimer = makeTimer(interval: 0.75) { [weak self] in
            guard let self, self.configurationURL != nil, !self.recording else { return }
            do { try self.reloadConfiguration(force: false) }
            catch { self.setConfigurationError(error.localizedDescription) }
        }
        let loginLaunch = LaunchPresentation.isLoginItem(NSAppleEventManager.shared().currentAppleEvent)
        let defaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool
        if LaunchPresentation.shouldShowSettings(explicit: options.showSettings, firstRun: firstRun,
                                                  loginItem: loginLaunch, defaultLaunch: defaultLaunch) { showSettings() }
        NotificationCenter.default.addObserver(self, selector: #selector(resignedActive), name: NSApplication.didResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshApplicationStatus), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshApplicationStatus), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resetHUD), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resetHUD), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(resetHUD), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    private func configureApplicationMenu() {
        let bar = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu(title: "OptHop")
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        applicationMenu.addItem(settingsItem)
        applicationMenu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 OptHop", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        applicationMenu.addItem(quit)
        applicationItem.submenu = applicationMenu
        bar.addItem(applicationItem)
        let fileItem = NSMenuItem()
        let file = NSMenu(title: "文件")
        // 交给响应链关闭当前窗口，不退出菜单栏应用。
        file.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileItem.submenu = file
        bar.addItem(fileItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [("剪切", "cut:", "x"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(NSMenuItem(title: title, action: NSSelectorFromString(selector), keyEquivalent: key))
        }
        editItem.submenu = edit
        bar.addItem(editItem)
        NSApp.mainMenu = bar
    }

    private func prepareConfiguration() throws -> URL {
        if let custom = options.configurationURL { return custom }
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OptHop", isDirectory: true)
        let destination = directory.appendingPathComponent("config.json")
        // 先记住位置，使首次创建失败时仍能从菜单中重试。
        configurationURL = destination
        if !FileManager.default.fileExists(atPath: destination.path) {
            firstRun = true
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard let source = Bundle.main.url(forResource: "config.example", withExtension: "json") else {
                throw ToolError("缺少默认配置，请通过 build.sh 构建应用，或使用 --config 指定文件。")
            }
            try FileManager.default.copyItem(at: source, to: destination)
        }
        return destination
    }

    private func reloadConfiguration(force: Bool) throws {
        let data: Data
        do { data = try Data(contentsOf: configurationURL) }
        catch {
            lastAttemptedData = nil
            throw ToolError("无法读取配置：\(configurationURL.path)\n\(error.localizedDescription)")
        }
        if !force && data == lastAttemptedData { return }
        lastAttemptedData = data
        let candidate = try Configuration.decode(data)
        let (candidates, issues) = resolve(candidate)
        if options.checkOnly && !issues.isEmpty { throw ToolError(issues.sorted { $0.key < $1.key }.map(\.value).joined(separator: "\n")) }
        try hotKeys.replace(with: paused || recording ? [] : candidates.map { $0.binding.shortcut })
        adopt(candidate, candidates: candidates, issues: issues)
        settings.history.removeAll()
    }

    private func resolve(_ candidate: Configuration) -> ([ResolvedBinding], [Int: String]) {
        let workspace = NSWorkspace.shared
        var candidates: [ResolvedBinding] = []
        var issues: [Int: String] = [:]
        for (index, binding) in candidate.bindings.enumerated() {
            let url: URL?
            if let path = binding.path {
                let target = URL(fileURLWithPath: path)
                url = Bundle(url: target)?.bundleIdentifier == binding.bundleID ? target : nil
            } else { url = workspace.urlForApplication(withBundleIdentifier: binding.bundleID) }
            guard let url else {
                issues[index] = "找不到应用 · 点击键位重新选择"
                continue
            }
            guard binding.enabled else { continue }
            let label = binding.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = label?.isEmpty == false ? label! : FileManager.default.displayName(atPath: url.path)
            candidates.append(ResolvedBinding(binding: binding, url: url, name: name, icon: workspace.icon(forFile: url.path)))
        }
        return (candidates, issues)
    }

    private func adopt(_ candidate: Configuration, candidates: [ResolvedBinding], issues: [Int: String]) {
        configuration = candidate
        resolved = candidates
        configurationError = nil
        settings.configuration = candidate
        settings.issues = issues
        settings.isError = false
        settings.message = issues.isEmpty ? "配置已载入 · 所有更改自动保存" : "有 \(issues.count) 个应用需要重新定位，其余快捷键正常工作"
        resetHUD()
        hud.configure(candidates) { [weak self] chord in self?.select(chord) }
        updateMenu()
        FileHandle.standardOutput.write(Data("已载入配置：\(configurationURL.path)（\(resolved.count) 个应用）\n".utf8))
    }

    private func saveConfiguration(_ input: Configuration) throws {
        var candidate = input
        candidate.version = 2
        let data = try candidate.encoded()
        _ = try Configuration.decode(data)
        if let current = try? Data(contentsOf: configurationURL), current != lastAttemptedData {
            throw ToolError("配置文件刚被外部修改，请稍候让列表更新后重试。")
        }
        let (candidates, issues) = resolve(candidate)
        // 新增或替换的目标必须有效；原来已经失效的项目仍可保留，且不影响其他项目。
        for index in issues.keys {
            let item = candidate.bindings[index]
            if item.enabled && !(configuration?.bindings.contains(where: { $0.bundleID == item.bundleID && $0.path == item.path }) ?? false) {
                throw ToolError("找不到 \(item.name ?? item.bundleID)，请重新选择已安装的应用。")
            }
        }
        if let previous = configuration {
            let backup = configurationURL.deletingLastPathComponent().appendingPathComponent("config.previous.json")
            try previous.encoded().write(to: backup, options: .atomic)
        }
        let oldShortcuts = paused || recording ? [] : resolved.map { $0.binding.shortcut }
        try hotKeys.replace(with: paused || recording ? [] : candidates.map { $0.binding.shortcut })
        do { try data.write(to: configurationURL, options: .atomic) }
        catch {
            do { try hotKeys.replace(with: oldShortcuts) }
            catch { setConfigurationError("保存失败且快捷键恢复失败，请重新加载配置：\(error.localizedDescription)") }
            throw error
        }
        lastAttemptedData = data
        adopt(candidate, candidates: candidates, issues: issues)
    }

    private func setRecording(_ active: Bool) throws {
        resetHUD()
        // 录制结束后等 Option 松开再恢复，避免同一次长按的重复事件触发应用。
        if !active && CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) {
            pendingRecordingResume = true
            return
        }
        pendingRecordingResume = false
        if !active { recording = false }
        do { try hotKeys.replace(with: active || paused ? [] : resolved.map { $0.binding.shortcut }) }
        catch { setConfigurationError("快捷键恢复失败，请通过高级菜单重新加载：\(error.localizedDescription)"); throw error }
        recording = active
    }

    @objc private func resignedActive() { settings.endRecording(); resetHUD() }
    @objc private func refreshApplicationStatus() { settings.refreshRunningApplications() }

    private func setPaused(_ active: Bool) throws {
        resetHUD()
        try hotKeys.replace(with: active || recording ? [] : resolved.map { $0.binding.shortcut })
        paused = active
        settings.paused = active
        updateMenu()
    }

    private func makeTimer(interval: TimeInterval, action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in MainActor.assumeIsolated { action() } }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func pollModifiers() {
        if recording {
            if pendingRecordingResume && !CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) {
                do { try setRecording(false) } catch { settings.report(error) }
            }
            return
        }
        guard let configuration, !paused, !recording else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let optionDown = flags.contains(.maskAlternate)
        var modifierMask: UInt32 = 0
        if optionDown { modifierMask |= UInt32(optionKey) }
        if flags.contains(.maskShift) { modifierMask |= UInt32(shiftKey) }
        if flags.contains(.maskControl) { modifierMask |= UInt32(controlKey) }
        if flags.contains(.maskCommand) { modifierMask |= UInt32(cmdKey) }
        let supported = modifierMask == UInt32(optionKey) || resolved.contains { $0.binding.shortcut.chord.modifiers == modifierMask }
        if previewUntil > now && !optionDown { return }
        previewUntil = 0
        guard configuration.hudEnabled else { if hud.isVisible { hud.hide() }; return }
        let visible = gesture.update(optionDown: optionDown, supportedModifiers: supported,
                                     now: now, delay: Double(configuration.hudDelayMilliseconds) / 1000)
        if visible { hud.show(modifiers: modifierMask) } else if hud.isVisible { hud.hide() }
    }

    private func select(_ chord: HotKeyChord) {
        guard !paused, !recording else { return }
        resetHUD()
        guard let entry = resolved.first(where: { $0.binding.shortcut.chord == chord }) else { return }
        let workspace = NSWorkspace.shared
        if let current = workspace.frontmostApplication, current.bundleIdentifier == entry.binding.bundleID {
            guard configuration?.hideOnRepeat != false else { return }
            // 单次隐藏失败只记录日志，不影响配置状态或显示常驻警告。
            if !current.hide() { logError("无法隐藏 \(entry.name)。") }
            return
        }
        // 启动较慢时忽略同一应用的重复请求；后续正常按键仍能隐藏/激活。
        guard opening.insert(entry.binding.bundleID).inserted else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let bundleID = entry.binding.bundleID
        workspace.openApplication(at: entry.url, configuration: configuration) { [weak self] _, error in
            let message = error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.opening.remove(bundleID)
                if let message { self?.setConfigurationError("启动/激活失败：\(message)"); NSSound.beep() }
            }
        }
    }

    @objc private func resetHUD() {
        previewUntil = 0
        gesture.suppressUntilRelease()
        hud.hide()
    }

    private func setConfigurationError(_ message: String) {
        guard configurationError != message else { return }
        configurationError = message
        logError(message)
        settings.report(ToolError(message))
        updateMenu()
    }

    private func updateMenu() {
        guard let statusItem else { return }
        statusItem.button?.title = configurationError != nil ? "⌥ ⚠︎" : (paused ? "⌥ Ⅱ" : "⌥")
        statusItem.button?.toolTip = configurationError ?? "OptHop · 按住 Option 查看应用"
        let menu = NSMenu()
        addItem("设置…", action: #selector(showSettings), to: menu)
        addItem("预览浮层", action: #selector(previewHUD), to: menu, enabled: !resolved.isEmpty && !paused)
        addItem(paused ? "恢复快捷键" : "暂停快捷键", action: #selector(togglePause), to: menu)
        let applications = NSMenu()
        for (index, entry) in resolved.enumerated() {
            let row = NSMenuItem(title: "\(entry.binding.shortcut.display) → \(entry.name)", action: #selector(menuSelect(_:)), keyEquivalent: "")
            row.tag = index
            row.target = self
            row.isEnabled = !paused
            let image = entry.icon.copy() as! NSImage
            image.size = NSSize(width: 18, height: 18)
            row.image = image
            applications.addItem(row)
        }
        applications.autoenablesItems = false
        let applicationsItem = NSMenuItem(title: "切换应用", action: nil, keyEquivalent: "")
        applicationsItem.submenu = applications
        menu.addItem(applicationsItem)
        if configurationError != nil { addItem("查看错误…", action: #selector(showConfigurationError), to: menu) }
        let advanced = NSMenu()
        addItem("重新加载配置", action: #selector(manualReload), to: advanced)
        addItem("编辑 JSON 配置…", action: #selector(editConfiguration), to: advanced, enabled: configurationURL != nil)
        addItem("显示配置文件", action: #selector(revealConfiguration), to: advanced, enabled: configurationURL != nil)
        let advancedItem = NSMenuItem(title: "高级", action: nil, keyEquivalent: "")
        advancedItem.submenu = advanced
        menu.addItem(advancedItem)
        menu.addItem(.separator())
        addItem("退出 OptHop", action: #selector(quitApp), to: menu)
        statusItem.menu = menu
    }

    private func addItem(_ title: String, action: Selector, to menu: NSMenu, enabled: Bool = true) {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
        row.target = self
        row.isEnabled = enabled
        menu.autoenablesItems = false
        menu.addItem(row)
    }

    @objc private func menuSelect(_ sender: NSMenuItem) {
        guard resolved.indices.contains(sender.tag) else { return }
        select(resolved[sender.tag].binding.shortcut.chord)
    }
    @objc private func showSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow(model: settings) }
        settingsWindow?.show()
    }
    @objc private func togglePause() { settings.togglePause() }
    func applicationDidBecomeActive(_ notification: Notification) { settings.loginItem.refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !LaunchPresentation.isLoginItem(NSAppleEventManager.shared().currentAppleEvent) else { return false }
        showSettings()
        return true
    }
    @objc private func previewHUD() {
        guard !paused, !recording else { return }
        resetHUD()
        hud.show()
        previewUntil = ProcessInfo.processInfo.systemUptime + 3
    }
    @objc private func editConfiguration() { NSWorkspace.shared.open(configurationURL) }
    @objc private func revealConfiguration() { NSWorkspace.shared.activateFileViewerSelecting([configurationURL]) }
    @objc private func manualReload() {
        do {
            if configurationURL == nil { configurationURL = try prepareConfiguration() }
            try reloadConfiguration(force: true)
        } catch { setConfigurationError(error.localizedDescription); showConfigurationError() }
    }
    @objc private func showConfigurationError() {
        guard let configurationError else { return }
        let alert = NSAlert()
        alert.messageText = "操作未完成"
        alert.informativeText = configurationError + "\n\n请在设置中修复，或通过高级菜单重新加载；已有有效配置继续工作。"
        alert.runModal()
    }
    @objc private func quitApp() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        settings.endRecording()
        modifierTimer?.invalidate()
        configurationTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        hud.hide()
        hotKeys.stop()
    }
}

let options: LaunchOptions
do { options = try LaunchOptions(arguments: Array(CommandLine.arguments.dropFirst())) }
catch { logError(error.localizedDescription); exit(EXIT_FAILURE) }
let app = NSApplication.shared
let delegate = AppDelegate(options: options)
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
