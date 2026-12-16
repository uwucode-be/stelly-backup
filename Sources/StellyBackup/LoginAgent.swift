import Foundation
import ServiceManagement
import StellyCore

/// "Open at login" for this app (see `LoginItem`).
enum LoginAgent {
    private static let item = LoginItem()
    static var isEnabled: Bool { item.isEnabled }

    static func set(_ enabled: Bool) throws {
        guard enabled else { return try item.disable() }
        guard let executable = Bundle.main.executablePath, Bundle.main.bundleIdentifier != nil else {
            throw CocoaError(.executableNotLoadable)
        }
        try item.enable(executable: executable)
    }

    /// Call at launch: keeps the path right if the app moved, and replaces the earlier
    /// `SMAppService` registration.
    static func repair() async throws {
        // ponytail: the old registration only exists on the first Mac; drop this later.
        let old = SMAppService.agent(plistName: "local.stelly.backup.agent.plist")
        let migrating = old.status == .enabled
        if migrating { try await old.unregister() }
        if migrating || isEnabled { try set(true) }
    }
}
