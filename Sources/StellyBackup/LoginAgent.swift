import ServiceManagement

/// Starts the app at login and restarts it after a crash (see the plist in Resources).
/// Both take effect from the next login: the copy running now was not started by launchd.
enum LoginAgent {
    private static var service: SMAppService { .agent(plistName: "local.stelly.backup.agent.plist") }
    static var isEnabled: Bool { service.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try service.register()
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } else {
            try service.unregister()
        }
    }
}
