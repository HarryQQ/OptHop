import AppKit
import Carbon
import ServiceManagement
import SwiftUI

@MainActor
final class LoginItemController: ObservableObject {
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var errorMessage: String?
    private let readStatus: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () throws -> Void

    init(readStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() }) {
        self.readStatus = readStatus
        self.register = register
        self.unregister = unregister
        refresh()
    }

    // 已注册但被系统禁用时仍可关闭开关，撤销这项注册。
    var isRegistered: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = readStatus() }

    func enableByDefaultIfNeeded(defaults: UserDefaults = .standard) {
        let key = "loginItemDefaultConfigured"
        guard !defaults.bool(forKey: key) else { refresh(); return }
        // 只初始化一次；后续尊重应用开关或系统登录项中的关闭操作。
        // 注册失败也不在每次启动时重复申请，用户可在设置中重试。
        defaults.set(true, forKey: key)
        refresh()
        if !isRegistered { setEnabled(true) }
    }

    func setEnabled(_ enabled: Bool) {
        refresh()
        errorMessage = nil
        do {
            if enabled && !isRegistered { try register() }
            else if !enabled && isRegistered { try unregister() }
        } catch {
            errorMessage = "无法更新登录启动：\(error.localizedDescription)"
        }
        // 系统状态是唯一依据；失败时不能留下虚假的开启状态，也不写入可导出的 JSON。
        refresh()
    }
}

struct LoginItemPreference: View {
    @ObservedObject var controller: LoginItemController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: SwiftUI.Binding(get: { controller.isRegistered }, set: { controller.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("登录时启动").font(.system(size: 13, weight: .medium))
                    Text("登录 Mac 后自动运行，只驻留菜单栏，不打开设置窗口。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).accessibilityLabel("登录时启动")
            if controller.status == .requiresApproval {
                HStack {
                    Text("等待系统允许，暂不会自动启动。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开登录项设置") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            if let message = controller.errorMessage {
                Text(message).font(.caption).foregroundStyle(.orange).textSelection(.enabled)
            }
        }
    }
}

enum LaunchPresentation {
    static func isLoginItem(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) || event.eventID == AEEventID(kAEReopenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
            || event.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }

    static func shouldShowSettings(explicit: Bool, firstRun: Bool, loginItem: Bool, defaultLaunch: Bool?) -> Bool {
        guard !loginItem else { return false }
        return explicit || (firstRun && defaultLaunch != false)
    }
}
