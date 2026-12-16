import Foundation
import ServiceManagement

public protocol LoginItemService {
    var isEnabled: Bool { get }
    func register() throws
}

public struct MainAppLoginItemService: LoginItemService {
    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }
}

/// Turns on Launch at Login the first time the app runs, then respects the user's choice.
/// Installs with saved settings count as already configured, so upgrades keep their current login item state.
public enum LaunchAtLoginDefault {
    public static let configuredKey = "launchAtLoginDefaultApplied"

    @discardableResult
    public static func applyIfNeeded(
        service: LoginItemService = MainAppLoginItemService(),
        defaults: UserDefaults = .standard,
        bundleURL: URL = Bundle.main.bundleURL
    ) -> Bool {
        guard bundleURL.pathExtension == "app" else { return false }
        guard !defaults.bool(forKey: configuredKey) else { return false }
        if defaults.object(forKey: FanController.modeDefaultsKey) != nil {
            defaults.set(true, forKey: configuredKey)
            return false
        }

        if !service.isEnabled {
            do {
                try service.register()
            } catch {
                return false
            }
        }
        defaults.set(true, forKey: configuredKey)
        return true
    }
}
