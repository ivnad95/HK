import AppKit
import HousekeepingCore

/// Native alerts for requests that arrive from outside (Finder Services, Shortcuts): asking before
/// results are replaced, and explaining a refusal. Shown as a sheet on the main window when there
/// is one (macOS 26 gives it the system glass look).
@MainActor
enum IntegrationPrompt {
    /// True when the user chose `action`. Escape and "Keep Current" leave everything as it is.
    static func confirm(title: String, message: String, action: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Keep Current").keyEquivalent = "\u{1b}"
        let answer = await run(alert)
        IntegrationRouter.log.notice("replace prompt answered: \(answer == .alertFirstButtonReturn ? "replace" : "keep", privacy: .public)")
        return answer == .alertFirstButtonReturn
    }

    /// Explains why a Finder request couldn't be opened.
    static func inform(title: String, message: String) async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        _ = await run(alert)
    }

    private static func run(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { CompanionModel.isMainWindow($0) && $0.isVisible && $0.attachedSheet == nil }) {
            return await alert.beginSheetModal(for: window)
        }
        return alert.runModal()
    }
}
