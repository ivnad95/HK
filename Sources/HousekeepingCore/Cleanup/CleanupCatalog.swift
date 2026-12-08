import Foundation

/// Groups and categories for Cleanup (SPEC §2.2). Explanations are local static text.
public enum CleanupCatalog {
    public static let systemJunk = CategoryGroup(
        id: "systemJunk", title: "System Junk", symbol: "shippingbox",
        summary: "Caches, logs and leftovers that apps and macOS rebuild on their own.")
    public static let mail = CategoryGroup(
        id: "mail", title: "Mail Attachments", symbol: "paperclip",
        summary: "Copies of attachments Mail has downloaded.")
    public static let trash = CategoryGroup(
        id: "trash", title: TrashWording.name == "Bin" ? "Bins" : "Trash Bins", symbol: "trash",
        summary: "What's already waiting in the \(TrashWording.name) on each disk.")
    public static let devices = CategoryGroup(
        id: "devices", title: "Device Backups", symbol: "iphone",
        summary: "Local iPhone and iPad backups.")
    public static let ai = CategoryGroup(
        id: "ai", title: "AI Clutter", symbol: "cpu",
        summary: "Downloaded local models and the caches of AI apps.")
    public static let developer = CategoryGroup(
        id: "developer", title: "Developer Junk", symbol: "hammer",
        summary: "Build data, simulator caches and package downloads that developer tools recreate.")

    public static let userCaches = CategoryInfo(
        id: "userCaches", group: systemJunk, title: "User Caches", symbol: "archivebox",
        explanation: "Apps keep temporary copies of downloaded and computed data here so they open faster. Removing them is safe: each app rebuilds what it needs, so the first launch afterwards may be a little slower. Caches that belong to macOS itself are listed but not preselected.",
        actionable: true)
    public static let systemCaches = CategoryInfo(
        id: "systemCaches", group: systemJunk, title: "System Caches", symbol: "archivebox.fill",
        explanation: "Caches shared by every account on this Mac, in /Library/Caches. Most belong to the system, and removing them needs administrator rights, so this version only shows them.",
        actionable: false)
    public static let userLogs = CategoryInfo(
        id: "userLogs", group: systemJunk, title: "User Logs", symbol: "doc.text",
        explanation: "Diagnostic text and crash reports written by apps you use. They help developers investigate problems. Apps don't need old logs to work.",
        actionable: true)
    public static let systemLogs = CategoryInfo(
        id: "systemLogs", group: systemJunk, title: "System Logs", symbol: "doc.text.fill",
        explanation: "Logs written by macOS and system services in /Library/Logs and /private/var/log. They're owned by the system and need administrator rights to remove, so they're listed only.",
        actionable: false)
    public static let brokenPreferences = CategoryInfo(
        id: "brokenPreferences", group: systemJunk, title: "Broken Preferences", symbol: "slider.horizontal.3",
        explanation: "Settings files that are damaged and can't be read. The app they belong to already ignores them and writes a fresh file with default settings.",
        actionable: true)
    public static let brokenLaunchItems = CategoryInfo(
        id: "brokenLaunchItems", group: systemJunk, title: "Broken Launch Items", symbol: "bolt.horizontal.circle",
        explanation: "Background jobs that point to a program that no longer exists, usually left behind by an app that was removed. They can't run. Removing the file only tidies up and takes effect at your next login. Items in system folders need administrator rights and are listed only.",
        actionable: true)
    public static let documentVersions = CategoryInfo(
        id: "documentVersions", group: systemJunk, title: "Document Versions", symbol: "clock.arrow.circlepath",
        explanation: "Older versions of documents that macOS keeps so you can browse and restore them. macOS manages and trims this store itself, so it's shown for information only.",
        actionable: false)
    public static let deletedUsers = CategoryInfo(
        id: "deletedUsers", group: systemJunk, title: "Deleted User Folders", symbol: "person.crop.circle.badge.xmark",
        explanation: "Home folders kept after an account was deleted from this Mac. They may hold someone's only copy of their files, so they're listed for you to check yourself.",
        actionable: false)
    public static let mailAttachments = CategoryInfo(
        id: "mailAttachments", group: mail, title: "Account Attachments", symbol: "envelope",
        explanation: "Attachments Mail has stored for each account. They live inside Mail's own data, which HouseKeeper never edits. To remove them, use Mail's own Remove Attachments command.",
        actionable: false)
    public static let mailDownloads = CategoryInfo(
        id: "mailDownloads", group: mail, title: "Mail Downloads", symbol: "arrow.down.doc",
        explanation: "Copies Mail made when you opened or previewed an attachment. The originals stay in your messages. Check before removing in case you edited one of these copies.",
        actionable: true)
    public static let trashBins = CategoryInfo(
        id: "trashBins", group: trash, title: TrashWording.name, symbol: "trash",
        explanation: "Items already in the \(TrashWording.name) on each disk. HouseKeeper itself never deletes anything. When you're sure, empty the \(TrashWording.name) from the sidebar or in Finder.",
        actionable: false)
    public static let iosBackups = CategoryInfo(
        id: "iosBackups", group: devices, title: "iPhone & iPad Backups", symbol: "iphone.gen3",
        explanation: "Full backups of your devices made by Finder. Remove a backup only if you have a newer one, or if you no longer need that device's data.",
        actionable: true)
    public static let aiModels = CategoryInfo(
        id: "aiModels", group: ai, title: "Local Models", symbol: "brain",
        explanation: "Model files downloaded by local AI tools such as Ollama, LM Studio and Hugging Face. They're often several gigabytes each. You'll need to download a model again before using it.",
        actionable: true)
    public static let aiAppCaches = CategoryInfo(
        id: "aiAppCaches", group: ai, title: "AI App Caches & Logs", symbol: "text.bubble",
        explanation: "Web caches and logs kept by AI chat and coding apps. The apps rebuild them, but you may need to wait a moment the next time they start.",
        actionable: true)

    // M18
    public static let appWebCaches = CategoryInfo(
        id: "appWebCaches", group: systemJunk, title: "App Web Caches", symbol: "globe",
        explanation: "Apps built on Chrome's engine, such as code editors and chat apps, keep their web caches next to their data instead of in the usual Caches folder. Each app rebuilds them as you use it. Caches of apps that are open now aren't ticked: quit the app first, or it keeps writing into the copy in the \(TrashWording.name).",
        actionable: true)
    public static let containerCaches = CategoryInfo(
        id: "containerCaches", group: systemJunk, title: "Sandboxed App Caches", symbol: "square.stack.3d.up",
        explanation: "App Store apps and other sandboxed apps keep their caches inside their own container, and rebuild them when needed. Reading other apps' containers needs Full Disk Access; without it HouseKeeper doesn't look, so macOS doesn't ask you about each app.",
        actionable: true)
    public static let xcodeBuildData = CategoryInfo(
        id: "xcodeBuildData", group: developer, title: "Xcode Build Data", symbol: "hammer",
        explanation: "Build products and indexes Xcode (and XcodeBuildMCP) keep for each project. They're recreated on the next build, which then takes longer. Projects that no longer exist, or weren't built for a while (30 days unless you change it in Settings › Scanning), are ticked.",
        actionable: true)
    public static let deviceSupport = CategoryInfo(
        id: "deviceSupport", group: developer, title: "Device Support Files", symbol: "cable.connector",
        explanation: "Debug symbols Xcode copied from each iPhone, iPad, Watch or TV system version you've run apps on. Xcode copies them again when a device with that version connects. Versions not used for a while (90 days unless you change it in Settings › Scanning) are ticked.",
        actionable: true)
    public static let simulatorCaches = CategoryInfo(
        id: "simulatorCaches", group: developer, title: "Simulator & Preview Caches", symbol: "ipad.and.iphone",
        explanation: "Caches of the Simulator and of SwiftUI previews, rebuilt the next time you run a simulator or a preview. Also simulators whose system version is no longer installed (they can't start again, but their data is kept for you to check), the clones Xcode makes for parallel test runs once they're a day old, and Playgrounds devices not used for a while. Your other simulators and the apps installed in them are left alone.",
        actionable: true)
    public static let xcodeArchives = CategoryInfo(
        id: "xcodeArchives", group: developer, title: "Xcode Archives", symbol: "archivebox",
        explanation: "Builds you archived to distribute. They hold the debug symbols you need to read crash reports from those versions, and they can't be recreated exactly. Remove only archives of versions you no longer support.",
        actionable: true)
    public static let packageCaches = CategoryInfo(
        id: "packageCaches", group: developer, title: "Package Caches", symbol: "cube.box",
        explanation: "Downloads kept by package managers such as npm, uv, pip, Cargo and Homebrew so installs are faster. Removing them is safe, but the next install downloads everything again and fails while you're offline, so none are ticked. Some managers link these files into your projects; the shared part only comes back once no project uses it.",
        actionable: true)
    // M24b
    public static let toolCaches = CategoryInfo(
        id: "toolCaches", group: developer, title: "Tool Caches & Logs", symbol: "wrench.adjustable",
        explanation: "Caches, logs and temporary files left by developer tools such as Xcode, Gradle, rustup, Flutter and npm. Each tool downloads or rebuilds what it needs, so nothing is lost, but the next run takes longer or needs the network; downloads aren't ticked. Logs and temporary files untouched for a month are ticked.",
        actionable: true)
    // M21
    public static let projectDependencies = CategoryInfo(
        id: "projectDependencies", group: developer, title: "Old Project Dependencies", symbol: "shippingbox",
        explanation: "Packages your projects installed (node_modules, Python environments, Rust builds). The project's lockfile installs them again exactly when you next work on it. Only projects that have one, and that nothing changed in for a while (60 days unless you change it in Settings › Scanning), are ticked; your own files in the project are never listed.",
        actionable: true)
    public static let toolLeftovers = CategoryInfo(
        id: "toolLeftovers", group: developer, title: "Developer Tool Leftovers", symbol: "wrench.and.screwdriver",
        explanation: "Temporary folders developer tools such as Frida unpack each time they run and leave behind when they stop early. The tool unpacks a new one when it needs it. Folders older than an hour are ticked.",
        actionable: true)
    public static let deviceUpdates = CategoryInfo(
        id: "deviceUpdates", group: devices, title: "Device Software Updates", symbol: "arrow.down.circle",
        explanation: "iPhone and iPad system updates that Finder downloaded to update or restore a device. Finder downloads a current one again when it needs it.",
        actionable: true)

    /// Display order.
    public static let all: [CategoryInfo] = [
        userCaches, systemCaches, appWebCaches, containerCaches, userLogs, systemLogs, brokenPreferences,
        brokenLaunchItems, documentVersions, deletedUsers, mailAttachments, mailDownloads, trashBins, iosBackups,
        deviceUpdates, aiModels, aiAppCaches, xcodeBuildData, deviceSupport, simulatorCaches, xcodeArchives,
        packageCaches, toolCaches, projectDependencies, toolLeftovers,
    ]

    /// Caches an open app keeps writing to: their items are held back while the owner runs (`OpenOwners`). M24b adds
    /// logs and crash queues (Crashpad recreates a moved queue only at the next launch), Chrome's local model and
    /// Xcode's tool caches.
    public static let closeOwnerFirst: Set<String> = [
        userCaches.id, appWebCaches.id, containerCaches.id, aiAppCaches.id, xcodeBuildData.id, simulatorCaches.id,
        userLogs.id, aiModels.id, toolCaches.id,
    ]
}

