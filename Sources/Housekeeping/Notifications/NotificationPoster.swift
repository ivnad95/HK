import AppKit
import HousekeepingCore
import os
import UserNotifications

/// Posts the companion's notifications through `UNUserNotificationCenter`.
/// Permission is requested only when the user turns a notification on in Settings, never at launch.
@MainActor @Observable
final class NotificationPoster {
    enum Authorization: Equatable {
        case unknown, notDetermined, allowed, denied
        /// Not running from an app bundle (e.g. `swift run`): the notification center isn't available.
        case unavailable
    }

    private(set) var authorization: Authorization = .unknown
    /// Called when the user clicks one of our notifications.
    @ObservationIgnored var onOpen: ((CompanionAlert?) -> Void)?
    /// Called when the user clicks an update notification.
    @ObservationIgnored var onUpdateAction: ((String) -> Void)?
    @ObservationIgnored private let delegate = NotificationDelegate()
    nonisolated private static let log = Logger(subsystem: "app.housekeeping", category: "notifications")

    /// `UNUserNotificationCenter.current()` traps outside an app bundle.
    let isAvailable = AppIdentity.bundleURL != nil

    init() {
        guard isAvailable else {
            authorization = .unavailable
            return
        }
        delegate.onResponse = { [weak self] alert in self?.onOpen?(alert) }
        delegate.onUpdateAction = { [weak self] version in self?.onUpdateAction?(version) }
        UNUserNotificationCenter.current().delegate = delegate
        Task { await refreshAuthorization() }
    }

    func refreshAuthorization() async {
        guard isAvailable else { return }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .notDetermined: authorization = .notDetermined
        case .denied: authorization = .denied
        case .authorized, .provisional, .ephemeral: authorization = .allowed
        @unknown default: authorization = .unknown
        }
    }

    /// The user just turned a notification on: ask macOS once, if it hasn't been asked yet.
    func requestIfNeeded() async {
        guard isAvailable else { return }
        await refreshAuthorization()
        guard authorization == .notDetermined else { return }
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            Self.log.notice("notification permission \(granted ? "granted" : "declined", privacy: .public)")
        } catch {
            Self.log.error("notification permission request failed: \(error.localizedDescription, privacy: .public)")
        }
        await refreshAuthorization()
    }

    func post(_ notice: CompanionNotice, sound: Bool) {
        guard isAvailable, authorization == .allowed else {
            Self.log.notice("notification \(notice.key, privacy: .public) not shown: not allowed")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.threadIdentifier = notice.alert.rawValue
        content.userInfo = ["alert": notice.alert.rawValue]
        if sound { content.sound = .default }
        let request = UNNotificationRequest(identifier: "\(notice.key)-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { Self.log.error("notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Posts an update alert to the user.
    func postUpdateNotification(version: String, notes: String) {
        guard isAvailable, authorization == .allowed else {
            Self.log.notice("update notification v\(version, privacy: .public) not shown: not allowed")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "HouseKeeper Update Available (v\(version))"
        let firstLine = notes.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        content.body = firstLine ?? "A new update of HouseKeeper is ready to download."
        content.sound = .default
        content.userInfo = ["action": "show_update", "version": version]
        let request = UNNotificationRequest(identifier: "hk-update-\(version)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { Self.log.error("update notification failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// A daily, opt-in Free preview alert. Returns true only if macOS accepted it.
    func postFreeUpdateNotification(version: String, build: Int) async -> Bool {
        guard isAvailable, authorization == .allowed else { return false }
        let content = UNMutableNotificationContent()
        content.title = "HouseKeeper Free update available"
        content.body = "Version \(version), build \(build). Review the preview release in HouseKeeper."
        content.threadIdentifier = "hk-free-preview"
        content.userInfo = ["action": "show_update", "version": version]
        let request = UNNotificationRequest(identifier: "hk-free-preview-\(build)", content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            return true
        } catch {
            Self.log.error("Free update notification failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// System Settings › Notifications › Housekeeper.
    func openSystemSettings() {
        let id = AppIdentity.bundleID
        let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
            ?? URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!
        NSWorkspace.shared.open(url)
    }
}

/// Shows banners while Housekeeper is frontmost and reports clicks.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    // Set once on the main actor before the delegate is installed.
    nonisolated(unsafe) var onResponse: (@MainActor (CompanionAlert?) -> Void)?
    nonisolated(unsafe) var onUpdateAction: (@MainActor (String) -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let action = response.notification.request.content.userInfo["action"] as? String, action == "show_update" {
            let version = (response.notification.request.content.userInfo["version"] as? String) ?? ""
            let handler = onUpdateAction
            await MainActor.run { handler?(version) }
            return
        }
        let raw = response.notification.request.content.userInfo["alert"] as? String
        let alert = raw.flatMap(CompanionAlert.init(rawValue:))
        let handler = onResponse
        await MainActor.run { handler?(alert) }
    }
}
