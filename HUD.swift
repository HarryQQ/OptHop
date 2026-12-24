import AppKit

@MainActor
struct ResolvedBinding {
    let binding: Binding
    let url: URL
    let name: String
    let icon: NSImage
}

private final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class HUD {
    private let panel: HUDPanel
    private var bindings: [ResolvedBinding] = []
    private var displayedModifiers: UInt32?
    private var onSelect: ((HotKeyChord) -> Void)?
    var isVisible: Bool { panel.isVisible }

    init() {
        panel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.setAccessibilityLabel("OptHop 应用切换器")
    }

    func configure(_ bindings: [ResolvedBinding], onSelect: @escaping (HotKeyChord) -> Void) {
        hide()
        self.bindings = bindings
        self.onSelect = onSelect
    }

    func show(modifiers: UInt32? = nil) {
        guard !bindings.isEmpty else { return }
        guard !panel.isVisible || displayedModifiers != modifiers else { return }
        displayedModifiers = modifiers
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let availableWidth = screen.visibleFrame.width - 48
        let columns = max(1, min(bindings.count, min(6, Int((availableWidth - 32) / 100))))
        let rows = (bindings.count + columns - 1) / columns
        let rowHeight = min(116.0, (screen.visibleFrame.height - 104) / CGFloat(rows))
        let width = CGFloat(columns * 100 + 32)
        let height = CGFloat(rows) * rowHeight + 56

        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 20
        background.layer?.masksToBounds = true

        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        for (index, entry) in bindings.enumerated() {
            let x = CGFloat(16 + (index % columns) * 100)
            let y = height - 16 - CGFloat(index / columns + 1) * rowHeight
            let tile = NSView(frame: NSRect(x: x, y: y, width: 100, height: rowHeight - 4))
            let matchesModifiers = modifiers == nil || modifiers == Modifier.option.carbonFlag || entry.binding.shortcut.chord.modifiers == modifiers
            tile.alphaValue = matchesModifiers ? 1 : 0.32
            if entry.binding.bundleID == frontmost {
                tile.wantsLayer = true
                tile.layer?.cornerRadius = 12
                tile.layer?.backgroundColor = NSColor(srgbRed: 0.36, green: 0.34, blue: 0.88, alpha: 0.15).cgColor
            }
            let iconSize = min(56, rowHeight - 60)
            let button = NSButton(frame: NSRect(x: (100 - iconSize) / 2, y: 47, width: iconSize, height: iconSize))
            button.image = entry.icon
            button.imageScaling = .scaleProportionallyUpOrDown
            button.isBordered = false
            button.title = ""
            button.tag = index
            button.target = self
            button.action = #selector(selectApp(_:))
            button.setAccessibilityLabel("\(entry.binding.shortcut.display)，\(entry.name)")
            tile.addSubview(button)

            let title = NSTextField(labelWithString: entry.name)
            title.frame = NSRect(x: 4, y: 26, width: 92, height: 18)
            title.font = .systemFont(ofSize: 12, weight: .medium)
            title.alignment = .center
            title.lineBreakMode = .byTruncatingTail
            title.toolTip = entry.name
            tile.addSubview(title)

            let shortcut = NSTextField(labelWithString: entry.binding.shortcut.display)
            shortcut.frame = NSRect(x: 4, y: 5, width: 92, height: 18)
            shortcut.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
            shortcut.textColor = .secondaryLabelColor
            shortcut.alignment = .center
            tile.addSubview(shortcut)
            background.addSubview(tile)
        }
        let caption = NSTextField(labelWithString: "按快捷键切换 · 松开 ⌥ 收起")
        caption.frame = NSRect(x: 16, y: 10, width: width - 32, height: 18)
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        background.addSubview(caption)
        panel.contentView = background
        let area = screen.visibleFrame
        panel.setFrame(NSRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    @objc private func selectApp(_ sender: NSButton) {
        guard bindings.indices.contains(sender.tag) else { return }
        onSelect?(bindings[sender.tag].binding.shortcut.chord)
    }
}
