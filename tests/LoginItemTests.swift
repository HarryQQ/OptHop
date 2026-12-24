import AppKit
import Carbon
import ServiceManagement

@main
struct LoginItemTests {
    @MainActor static func main() throws {
        var systemStatus = SMAppService.Status.notRegistered
        var registrations = 0
        var removals = 0
        var fail = false
        let controller = LoginItemController(readStatus: { systemStatus }, register: {
            registrations += 1
            if fail { throw NSError(domain: "LoginItemTests", code: 1) }
            systemStatus = .enabled
        }, unregister: {
            removals += 1
            if fail { throw NSError(domain: "LoginItemTests", code: 2) }
            systemStatus = .notRegistered
        })
        precondition(!controller.isRegistered)
        controller.setEnabled(true)
        controller.setEnabled(true)
        precondition(controller.status == .enabled && registrations == 1)
        // 系统外部禁用后，刷新为待允许状态；用户仍能撤销注册。
        systemStatus = .requiresApproval
        controller.refresh()
        precondition(controller.isRegistered && controller.status == .requiresApproval)
        controller.setEnabled(false)
        controller.setEnabled(false)
        precondition(!controller.isRegistered && removals == 1)
        fail = true
        controller.setEnabled(true)
        precondition(!controller.isRegistered && controller.errorMessage != nil)
        systemStatus = .enabled
        controller.setEnabled(false)
        precondition(controller.isRegistered && controller.errorMessage != nil)
        fail = false
        controller.setEnabled(false)
        precondition(!controller.isRegistered && controller.errorMessage == nil)

        let domain = "OptHop.LoginItemTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let previousRegistrations = registrations
        controller.enableByDefaultIfNeeded(defaults: defaults)
        precondition(controller.status == .enabled && registrations == previousRegistrations + 1)
        controller.setEnabled(false)
        controller.enableByDefaultIfNeeded(defaults: defaults)
        precondition(!controller.isRegistered && registrations == previousRegistrations + 1)
        // 系统中关闭后，不重新注册以绕过系统选择。
        systemStatus = .requiresApproval
        controller.enableByDefaultIfNeeded(defaults: defaults)
        precondition(controller.status == .requiresApproval && registrations == previousRegistrations + 1)

        let normal = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenApplication),
                                            targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        precondition(!LaunchPresentation.isLoginItem(normal))
        let login = normal.copy() as! NSAppleEventDescriptor
        login.setParam(NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)), forKeyword: AEKeyword(keyAEPropData))
        precondition(LaunchPresentation.isLoginItem(login))
        let direct = normal.copy() as! NSAppleEventDescriptor
        direct.setParam(NSAppleEventDescriptor(boolean: true), forKeyword: AEKeyword(keyAELaunchedAsLogInItem))
        precondition(LaunchPresentation.isLoginItem(direct))
        precondition(!LaunchPresentation.isLoginItem(nil))
        // 登录启动即使缺失配置或带有设置参数，也不会弹窗。
        for firstRun in [false, true] {
            for explicit in [false, true] {
                precondition(!LaunchPresentation.shouldShowSettings(explicit: explicit, firstRun: firstRun, loginItem: true, defaultLaunch: nil))
            }
        }
        precondition(!LaunchPresentation.shouldShowSettings(explicit: false, firstRun: true, loginItem: false, defaultLaunch: false))
        precondition(!LaunchPresentation.shouldShowSettings(explicit: false, firstRun: false, loginItem: false, defaultLaunch: true))
        precondition(LaunchPresentation.shouldShowSettings(explicit: false, firstRun: true, loginItem: false, defaultLaunch: true))
        precondition(LaunchPresentation.shouldShowSettings(explicit: true, firstRun: false, loginItem: false, defaultLaunch: true))
        print("通过：登录项启停、幂等操作、系统外部状态刷新、注册/注销失败回退。")
        print("通过：首次默认开启；手动关闭和系统禁用后不自动重新开启。")
        print("通过：登录启动不弹设置窗口；正常首次启动及显式打开设置保留。")
    }
}
