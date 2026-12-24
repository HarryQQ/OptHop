import AppKit

// 独立渲染验证入口，直接复用正式 HUD，不注册快捷键、不改用户配置。
@main
struct HUDPreview {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let workspace = NSWorkspace.shared
        let apps = [("com.apple.finder", "Finder"), ("com.apple.Safari", "Safari"), ("com.apple.TextEdit", "TextEdit")]
        var rows = (0..<10).compactMap { index -> ResolvedBinding? in
            let (id, name) = apps[index % apps.count]
            guard let url = workspace.urlForApplication(withBundleIdentifier: id) else { return nil }
            return ResolvedBinding(binding: Binding(digit: (index + 1) % 10, name: name, bundleID: id),
                                   url: url, name: name, icon: workspace.icon(forFile: url.path))
        }
        if let path = CommandLine.arguments.dropFirst().first {
            let config = try Configuration.decode(Data(contentsOf: URL(fileURLWithPath: path)))
            rows = config.bindings.compactMap { binding in
                guard let url = binding.path.map({ URL(fileURLWithPath: $0) }) ?? workspace.urlForApplication(withBundleIdentifier: binding.bundleID) else { return nil }
                return ResolvedBinding(binding: binding, url: url, name: binding.name ?? binding.bundleID,
                                       icon: workspace.icon(forFile: url.path))
            }
        }
        let hud = HUD()
        hud.configure(rows) { digit in print("selected: \(digit)") }
        hud.show()
        app.run()
        withExtendedLifetime(hud) {}
    }
}
