import AppIntents
import HousekeepingCore

// Shortcuts actions (SPEC §2.5 "Uninstall app", plus Run Smart Care and Free Space).
// `scripts/bundle.d/20-appintents.sh` turns these into `Contents/Resources/Metadata.appintents`,
// which is what Shortcuts reads; without it the actions compile but stay invisible.

/// An installed app, as offered in the Shortcuts picker: the apps the uninstaller lists.
struct ShortcutAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let defaultQuery = ShortcutAppQuery()

    /// The bundle path.
    let id: String
    let name: String
    let bundleID: String?

    init(_ app: ShortcutApp) {
        id = app.id
        name = app.name
        bundleID = app.bundleID
    }

    var displayRepresentation: DisplayRepresentation {
        if let bundleID { return DisplayRepresentation(title: "\(name)", subtitle: "\(bundleID)") }
        return DisplayRepresentation(title: "\(name)")
    }
}

/// Lists apps read-only, fresh on every call (apps come and go). Apps the uninstaller would
/// refuse (Housekeeper itself, apps on read-only disks) aren't offered.
struct ShortcutAppQuery: EntityStringQuery {
    private func apps() -> [ShortcutApp] {
        ShortcutAppCatalog(roots: .fromEnvironment()).list().filter { $0.lockReason == nil }
    }

    func entities(for identifiers: [String]) async throws -> [ShortcutAppEntity] {
        let wanted = Set(identifiers)
        return apps().filter { wanted.contains($0.id) }.map(ShortcutAppEntity.init)
    }

    func entities(matching string: String) async throws -> [ShortcutAppEntity] {
        ShortcutAppCatalog.search(string, in: apps()).map(ShortcutAppEntity.init)
    }

    func suggestedEntities() async throws -> [ShortcutAppEntity] {
        apps().map(ShortcutAppEntity.init)
    }
}

/// Opens the uninstaller with the app selected and its files listed. It never removes anything:
/// the user clicks Uninstall and confirms in Housekeeper.
struct UninstallAppIntent: AppIntent {
    static let title: LocalizedStringResource = "Uninstall App"
    static let description = IntentDescription(
        "Opens Housekeeper's uninstaller with the app selected and its files listed. Nothing is removed until you click Uninstall and confirm in Housekeeper.")
    static let openAppWhenRun = true

    @Parameter(title: "App", requestValueDialog: "Which app do you want to uninstall?")
    var app: ShortcutAppEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Review uninstalling \(\.$app)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let router = await IntegrationRouter.ready() else {
            return .result(dialog: "Housekeeper isn't ready yet. Try again in a moment.")
        }
        let outcome = await router.uninstall(appAt: app.id)
        return .result(dialog: "\(outcome.message)")
    }
}

/// Opens Housekeeper and starts a Smart Care scan (read-only; cleaning needs a confirmation).
struct RunSmartCareIntent: AppIntent {
    static let title: LocalizedStringResource = "System Overview"
    static let description = IntentDescription(
        "Opens Housekeeper and starts a Smart Care scan. Scanning only reads; you review the results and choose what to clean.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let router = await IntegrationRouter.ready() else {
            return .result(dialog: "Housekeeper isn't ready yet. Try again in a moment.")
        }
        return .result(dialog: "\(router.runSmartCare().message)")
    }
}

/// Free space on the startup disk, in bytes. Read-only; Housekeeper stays in the background.
struct FreeSpaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Free Space"
    static let description = IntentDescription(
        "Returns the space available on the startup disk, in bytes, including space macOS can free up on demand. Nothing is changed.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        guard let report = FreeSpaceReport.read(roots: .fromEnvironment()) else { throw FreeSpaceUnavailable() }
        return .result(value: Int(report.available), dialog: "\(report.summary)")
    }
}

struct FreeSpaceUnavailable: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "The startup disk's free space couldn't be read." }
}

struct HousekeepingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: UninstallAppIntent(),
                    phrases: ["Uninstall \(\.$app) with \(.applicationName)", "Uninstall an app with \(.applicationName)"],
                    shortTitle: "Uninstall App", systemImageName: "trash.square")
        AppShortcut(intent: RunSmartCareIntent(),
                    phrases: ["Run System Overview in \(.applicationName)", "Check my Mac with \(.applicationName)"],
                    shortTitle: "System Overview", systemImageName: "sparkles")
        AppShortcut(intent: FreeSpaceIntent(),
                    phrases: ["Get free space with \(.applicationName)", "How much space is free in \(.applicationName)"],
                    shortTitle: "Free Space", systemImageName: "internaldrive")
    }
}
