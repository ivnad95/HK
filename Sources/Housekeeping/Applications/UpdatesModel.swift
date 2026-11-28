import AppKit
import HousekeepingCore
import SwiftUI

/// "Check for Updates": runs only when the user clicks. Links out; never installs.
@MainActor @Observable
final class UpdatesModel {
    enum State { case idle, checking(done: Int, total: Int), done(UpdateReport) }

    let roots: Roots
    private let commands: any CommandRunning
    var state: State = .idle
    var expandedNotes: Set<String> = []
    /// Called with each finished report (the module's sidebar badge).
    @ObservationIgnored var onReport: ((UpdateReport) -> Void)?

    init(roots: Roots, commands: any CommandRunning) {
        self.roots = roots
        self.commands = commands
    }

    var isChecking: Bool { if case .checking = state { true } else { false } }

    var homebrewInstalled: Bool { Homebrew.executable(roots) != nil }

    func check(_ apps: [AppRecord]) {
        guard !isChecking else { return }
        let feeds = apps.filter { !$0.isAppStore && $0.sparkleFeed != nil }.count
        state = .checking(done: 0, total: feeds)
        let checker = UpdateChecker(roots: roots, runner: commands)
        Task {
            let report = await checker.check(apps) { done, total in
                Task { @MainActor in
                    if case .checking = self.state { self.state = .checking(done: done, total: total) }
                }
            }
            state = .done(report)
            onReport?(report)
        }
    }

    // MARK: Links (open in the browser or App Store; nothing is downloaded by Housekeeper)

    static let appStoreUpdates = URL(string: "macappstore://showUpdatesPage")!

    func open(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["https", "http", "macappstore"].contains(scheme) else { return }
        NSWorkspace.shared.open(url)
    }
}
