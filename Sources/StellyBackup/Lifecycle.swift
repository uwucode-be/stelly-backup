import AppKit

/// Relays macOS events to the model and lets running work stop before quitting.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var replied = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { AppModel.shared.volumesChanged() }
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppModel.shared.tick() }
        }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.tick() }
        }
        // LSUIElement hides the app from the Dock and Cmd-Tab: show it while a real window is open.
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.syncActivationPolicy(closing: nil) }
        }
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated { Self.syncActivationPolicy(closing: closing) }
        }
        AppModel.shared.start()
    }

    @MainActor private static func syncActivationPolicy(closing: NSWindow?) {
        let open = NSApp.windows.contains {
            $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel)
        }
        let policy: NSApplication.ActivationPolicy = open ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// Covers the menu, Cmd-Q and logging out: restic must not outlive the app.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        replied = false
        Task { @MainActor in
            await AppModel.shared.stop()
            self.quitNow(sender)
        }
        // A disk that no longer answers must not make the app impossible to quit.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(30))
            self.quitNow(sender)
        }
        return .terminateLater
    }

    @MainActor private func quitNow(_ sender: NSApplication) {
        guard !replied else { return }
        replied = true
        sender.reply(toApplicationShouldTerminate: true)
    }
}
