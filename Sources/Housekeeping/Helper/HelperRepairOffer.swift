import AppKit

/// At launch, when the installed helper is registered but doesn't answer (or isn't this copy's): one alert on the main
/// window offering Repair. Repair runs only if the user clicks it.
@MainActor
enum HelperRepairOffer {
    static func present(reason: String, on window: NSWindow, repair: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Housekeeper's helper isn't working"
        alert.informativeText = """
            \(reason)

            Repair removes the helper and registers it again; macOS may ask you to allow it in Login Items. Until then, \
            items your account can't move are left where they are, and admin tasks ask for your password.
            """
        alert.addButton(withTitle: "Repair")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { repair() }
        }
    }
}
