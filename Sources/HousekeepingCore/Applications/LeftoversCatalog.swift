import Foundation

/// Groups and categories for the Applications leftovers review. Explanations are local text.
public enum LeftoversCatalog {
    public static let leftovers = CategoryGroup(
        id: "leftovers", title: "App Leftovers", symbol: "puzzlepiece.extension",
        summary: "Support files named after apps that are no longer installed.")
    public static let installers = CategoryGroup(
        id: "installers", title: "Unused Installers", symbol: "shippingbox.and.arrow.backward",
        summary: "Disk images and installer packages in Downloads that aren't in use.")

    static let leftoverExplanation = "Files and folders named after an app that isn't installed on this Mac any more. They usually stay behind after an app was deleted. Some command-line tools and plug-ins keep files like these without having an app, so nothing here is preselected: check each one before removing. Files from macOS itself are never listed."

    static func leftover(_ id: String, _ title: String, _ symbol: String, _ where: String) -> CategoryInfo {
        CategoryInfo(id: id, group: leftovers, title: title, symbol: symbol,
                     explanation: "\(`where`) \(leftoverExplanation)", actionable: true)
    }

    public static let support = leftover("leftoverSupport", "Application Support", "folder",
                                         "From ~/Library/Application Support and Application Scripts.")
    public static let caches = leftover("leftoverCaches", "Caches", "archivebox", "From ~/Library/Caches.")
    public static let preferences = leftover("leftoverPreferences", "Preferences", "slider.horizontal.3",
                                             "From ~/Library/Preferences.")
    public static let containers = leftover("leftoverContainers", "Containers", "shippingbox",
                                            "Sandboxed app data from ~/Library/Containers.")
    public static let savedState = leftover("leftoverSavedState", "Saved Window State", "macwindow.on.rectangle",
                                            "Window positions from ~/Library/Saved Application State.")
    public static let logs = leftover("leftoverLogs", "Logs", "doc.text", "From ~/Library/Logs.")
    public static let webData = leftover("leftoverWebData", "Web Data", "globe",
                                         "Cookies and website storage from ~/Library/HTTPStorages, WebKit and Cookies.")

    public static let diskImages = CategoryInfo(
        id: "installerImages", group: installers, title: "Disk Images", symbol: "externaldrive",
        explanation: "Disk images (.dmg) in your Downloads folder that aren't mounted right now. Once the app inside is installed, the image isn't needed any more. Images older than a week are preselected; newer ones are left for you to check.",
        actionable: true)
    public static let packages = CategoryInfo(
        id: "installerPackages", group: installers, title: "Installer Packages", symbol: "shippingbox",
        explanation: "Installer packages (.pkg) in your Downloads folder. Installing a package copies its contents into place, so the package file itself isn't needed afterwards. Packages older than a week are preselected.",
        actionable: true)

    /// Display order.
    public static let all: [CategoryInfo] = [support, caches, preferences, containers, savedState, logs, webData,
                                             diskImages, packages]

    static func info(_ id: String) -> CategoryInfo? { all.first { $0.id == id } }
}
