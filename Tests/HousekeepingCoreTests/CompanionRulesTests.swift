import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Companion notification rules")
struct CompanionRulesTests {
    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let gb: Int64 = 1_000_000_000

    private func status(disk available: Int64? = 400_000_000_000, memory: MemoryPressure = .normal,
                        trash: TrashStatus? = TrashStatus(state: .measured, bytes: 100, items: 1),
                        drives: [String] = [], at date: Date) -> CompanionStatus {
        CompanionStatus(disk: available.map { DiskStatus(name: "Macintosh HD", total: 1_000_000_000_000, available: $0) },
                        memory: memory, trash: trash,
                        drives: drives.map { ExternalDrive(id: $0, name: "Drive \($0)", volumes: [
                            ExternalVolume(url: URL(fileURLWithPath: "/Volumes/\($0)"), name: $0, total: 500, available: 200),
                        ]) },
                        takenAt: date)
    }

    private func allOn() -> NotificationSettings {
        var settings = NotificationSettings()
        settings.smartCareReminder = true
        settings.trashTooLarge = true
        settings.lowDiskSpace = true
        settings.lowMemory = true
        settings.driveConnected = true
        return settings
    }

    private func kinds(_ notices: [CompanionNotice]) -> [CompanionAlert] { notices.map(\.alert) }

    @Test func everythingOffSendsNothing() {
        var state = CompanionAlertState()
        let bad = status(disk: 1 * gb, memory: .critical, trash: TrashStatus(state: .measured, bytes: 90 * gb, items: 9),
                         drives: ["a"], at: start)
        #expect(NotificationRules.evaluate(status: bad, settings: NotificationSettings(), lastSmartCare: nil,
                                           now: start, state: &state).isEmpty)
        let more = status(disk: 1 * gb, memory: .critical, drives: ["a", "b"], at: start + 600)
        #expect(NotificationRules.evaluate(status: more, settings: NotificationSettings(), lastSmartCare: nil,
                                           now: start + 600, state: &state).isEmpty)
        #expect(state.lastSent.isEmpty)
    }

    @Test func defaultsMatchTheSpec() {
        let defaults = NotificationSettings()
        #expect(defaults.smartCareReminderDays == 7)
        #expect(defaults.trashThresholdBytes == 2 * gb)
        #expect(defaults.lowDiskThresholdBytes == 50 * gb)
    }

    // MARK: Trash

    @Test func trashAboveThresholdNotifiesThenCoolsDown() throws {
        var settings = NotificationSettings()
        settings.trashTooLarge = true
        var state = CompanionAlertState()
        let big = TrashStatus(state: .measured, bytes: 3 * gb, items: 12)
        let first = NotificationRules.evaluate(status: status(trash: big, at: start), settings: settings,
                                               lastSmartCare: nil, now: start, state: &state)
        #expect(kinds(first) == [.trashTooLarge])
        #expect(try #require(first.first).title.contains("3 GB"))
        for minutes in [1, 60, 23 * 60] as [TimeInterval] {
            let now = start + minutes * 60
            #expect(NotificationRules.evaluate(status: status(trash: big, at: now), settings: settings,
                                               lastSmartCare: nil, now: now, state: &state).isEmpty)
        }
        let later = start + 24 * 3600 + 1
        #expect(kinds(NotificationRules.evaluate(status: status(trash: big, at: later), settings: settings,
                                                 lastSmartCare: nil, now: later, state: &state)) == [.trashTooLarge])
    }

    @Test(arguments: [(Int64(2_000_000_000), false), (2_000_000_001, true), (100, false)])
    func trashThresholdIsStrictlyAbove(bytes: Int64, fires: Bool) {
        var settings = NotificationSettings()
        settings.trashTooLarge = true
        var state = CompanionAlertState()
        let notices = NotificationRules.evaluate(
            status: status(trash: TrashStatus(state: .measured, bytes: bytes, items: 1), at: start),
            settings: settings, lastSmartCare: nil, now: start, state: &state)
        #expect(notices.isEmpty == !fires)
    }

    @Test func customTrashThreshold() {
        var settings = NotificationSettings()
        settings.trashTooLarge = true
        settings.trashThresholdBytes = 500_000_000
        var state = CompanionAlertState()
        let notices = NotificationRules.evaluate(
            status: status(trash: TrashStatus(state: .measured, bytes: 600_000_000, items: 1), at: start),
            settings: settings, lastSmartCare: nil, now: start, state: &state)
        #expect(kinds(notices) == [.trashTooLarge])
    }

    @Test func unreadableOrUnknownTrashNeverNotifies() {
        var settings = NotificationSettings()
        settings.trashTooLarge = true
        var state = CompanionAlertState()
        for trash in [TrashStatus(state: .needsFullDiskAccess), TrashStatus(state: .unavailable("x"), bytes: 9 * gb), nil] {
            #expect(NotificationRules.evaluate(status: status(trash: trash, at: start), settings: settings,
                                               lastSmartCare: nil, now: start, state: &state).isEmpty)
        }
    }

    // MARK: Disk

    @Test func lowDiskBelowThresholdWithCooldown() {
        var settings = NotificationSettings()
        settings.lowDiskSpace = true
        var state = CompanionAlertState()
        #expect(NotificationRules.evaluate(status: status(disk: 50 * gb, at: start), settings: settings,
                                           lastSmartCare: nil, now: start, state: &state).isEmpty)
        let low = NotificationRules.evaluate(status: status(disk: 30 * gb, at: start), settings: settings,
                                             lastSmartCare: nil, now: start, state: &state)
        #expect(kinds(low) == [.lowDiskSpace])
        #expect(low.first?.title == "Macintosh HD is getting full")
        let soon = start + 11 * 3600
        #expect(NotificationRules.evaluate(status: status(disk: 20 * gb, at: soon), settings: settings,
                                           lastSmartCare: nil, now: soon, state: &state).isEmpty)
        let later = start + 12 * 3600
        #expect(kinds(NotificationRules.evaluate(status: status(disk: 20 * gb, at: later), settings: settings,
                                                 lastSmartCare: nil, now: later, state: &state)) == [.lowDiskSpace])
    }

    @Test func lowDiskCustomThresholdAndMissingDisk() {
        var settings = NotificationSettings()
        settings.lowDiskSpace = true
        settings.lowDiskThresholdBytes = 10 * gb
        var state = CompanionAlertState()
        #expect(NotificationRules.evaluate(status: status(disk: 30 * gb, at: start), settings: settings,
                                           lastSmartCare: nil, now: start, state: &state).isEmpty)
        #expect(NotificationRules.evaluate(status: status(disk: nil, at: start), settings: settings,
                                           lastSmartCare: nil, now: start, state: &state).isEmpty)
        #expect(kinds(NotificationRules.evaluate(status: status(disk: 9 * gb, at: start), settings: settings,
                                                 lastSmartCare: nil, now: start, state: &state)) == [.lowDiskSpace])
    }

    // MARK: Memory

    @Test func criticalMemoryNotifiesAtOnce() {
        var settings = NotificationSettings()
        settings.lowMemory = true
        var state = CompanionAlertState()
        let notices = NotificationRules.evaluate(status: status(memory: .critical, at: start), settings: settings,
                                                 lastSmartCare: nil, now: start, state: &state)
        #expect(kinds(notices) == [.lowMemory])
        #expect(notices.first?.title == "Memory pressure is critical")
    }

    @Test func elevatedMemoryMustLastTwoMinutes() {
        var settings = NotificationSettings()
        settings.lowMemory = true
        var state = CompanionAlertState()
        func check(_ pressure: MemoryPressure, after seconds: TimeInterval) -> [CompanionAlert] {
            let now = start + seconds
            return kinds(NotificationRules.evaluate(status: status(memory: pressure, at: now), settings: settings,
                                                    lastSmartCare: nil, now: now, state: &state))
        }
        #expect(check(.warning, after: 0).isEmpty)
        #expect(check(.warning, after: 60).isEmpty)
        #expect(check(.normal, after: 90).isEmpty)     // back to normal: the stretch starts over
        #expect(check(.warning, after: 120).isEmpty)
        #expect(check(.warning, after: 200).isEmpty)
        #expect(check(.warning, after: 240) == [.lowMemory])
        #expect(check(.critical, after: 300).isEmpty)  // cooldown (2 h)
        #expect(check(.critical, after: 240 + 2 * 3600) == [.lowMemory])
    }

    @Test func unknownMemoryNeverNotifies() {
        var settings = NotificationSettings()
        settings.lowMemory = true
        var state = CompanionAlertState()
        for minute in 0..<10 {
            let now = start + Double(minute) * 60
            #expect(NotificationRules.evaluate(status: status(memory: .unknown, at: now), settings: settings,
                                               lastSmartCare: nil, now: now, state: &state).isEmpty)
        }
    }

    // MARK: Drives

    @Test func driveConnectedOnlyForNewDrives() throws {
        var settings = NotificationSettings()
        settings.driveConnected = true
        var state = CompanionAlertState()
        func check(_ drives: [String], after seconds: TimeInterval) -> [CompanionNotice] {
            let now = start + seconds
            return NotificationRules.evaluate(status: status(drives: drives, at: now), settings: settings,
                                              lastSmartCare: nil, now: now, state: &state)
        }
        #expect(check(["a"], after: 0).isEmpty)                    // already connected at launch
        let added = check(["a", "b"], after: 60)
        #expect(added.map(\.key) == ["driveConnected:b"])
        #expect(try #require(added.first).title == "“Drive b” is connected")
        #expect(check(["a", "b"], after: 120).isEmpty)              // still connected
        #expect(check(["a"], after: 180).isEmpty)                   // unplugged
        #expect(check(["a", "b"], after: 240).isEmpty)              // replugged within 10 min: cooldown
        #expect(check(["a"], after: 300).isEmpty)
        #expect(check(["a", "b", "c"], after: 60 + 600).map(\.key) == ["driveConnected:b", "driveConnected:c"])
    }

    @Test func drivesSeenWhileSwitchedOffAreNotAnnouncedLater() {
        var settings = NotificationSettings()
        var state = CompanionAlertState()
        _ = NotificationRules.evaluate(status: status(drives: [], at: start), settings: settings,
                                       lastSmartCare: nil, now: start, state: &state)
        _ = NotificationRules.evaluate(status: status(drives: ["a"], at: start + 60), settings: settings,
                                       lastSmartCare: nil, now: start + 60, state: &state)
        settings.driveConnected = true
        #expect(NotificationRules.evaluate(status: status(drives: ["a"], at: start + 120), settings: settings,
                                           lastSmartCare: nil, now: start + 120, state: &state).isEmpty)
    }

    // MARK: Smart Care reminder

    @Test func reminderWhenSmartCareNeverRan() throws {
        var settings = NotificationSettings()
        settings.smartCareReminder = true
        var state = CompanionAlertState()
        let notices = NotificationRules.evaluate(status: status(at: start), settings: settings, lastSmartCare: nil,
                                                 now: start, state: &state)
        #expect(kinds(notices) == [.smartCareReminder])
        #expect(try #require(notices.first).body.contains("hasn't checked"))
    }

    @Test func weeklyReminderCountsFromLastRunAndLastReminder() throws {
        var settings = NotificationSettings()
        settings.smartCareReminder = true
        var state = CompanionAlertState()
        let day: TimeInterval = 86_400
        let lastRun = start
        func check(day offset: Double, lastRun: Date) -> [CompanionNotice] {
            let now = start + offset * day
            return NotificationRules.evaluate(status: status(at: now), settings: settings, lastSmartCare: lastRun,
                                              now: now, state: &state)
        }
        #expect(check(day: 3, lastRun: lastRun).isEmpty)
        #expect(check(day: 6.9, lastRun: lastRun).isEmpty)
        let due = check(day: 8, lastRun: lastRun)
        #expect(kinds(due) == [.smartCareReminder])
        #expect(try #require(due.first).body.contains("8 days"))
        #expect(check(day: 9, lastRun: lastRun).isEmpty)            // the reminder resets the clock
        #expect(check(day: 14.9, lastRun: lastRun).isEmpty)
        #expect(kinds(check(day: 15, lastRun: lastRun)) == [.smartCareReminder])
        let ranAgain = start + 16 * day
        #expect(check(day: 22, lastRun: ranAgain).isEmpty)          // Smart Care ran on day 16
        #expect(kinds(check(day: 23, lastRun: ranAgain)) == [.smartCareReminder])
    }

    @Test func reminderIntervalIsConfigurableAndAtLeastADay() {
        var settings = NotificationSettings()
        settings.smartCareReminder = true
        settings.smartCareReminderDays = 3
        var state = CompanionAlertState()
        let now = start + 3 * 86_400
        #expect(kinds(NotificationRules.evaluate(status: status(at: now), settings: settings, lastSmartCare: start,
                                                 now: now, state: &state)) == [.smartCareReminder])
        settings.smartCareReminderDays = 0
        var fresh = CompanionAlertState()
        let soon = start + 3600
        #expect(NotificationRules.evaluate(status: status(at: soon), settings: settings, lastSmartCare: start,
                                           now: soon, state: &fresh).isEmpty)
    }

    @Test func armingDelaysTheFirstReminder() {
        var settings = NotificationSettings()
        settings.smartCareReminder = true
        var state = CompanionAlertState()
        state.armReminder(now: start)
        state.armReminder(now: start + 86_400) // arming again keeps the first date
        func check(day: Double) -> [CompanionAlert] {
            let now = start + day * 86_400
            return kinds(NotificationRules.evaluate(status: status(at: now), settings: settings, lastSmartCare: nil,
                                                    now: now, state: &state))
        }
        #expect(check(day: 1).isEmpty)
        #expect(check(day: 6.9).isEmpty)
        #expect(check(day: 7) == [.smartCareReminder])
    }

    // MARK: Combined + persistence

    @Test func severalNoticesInOneReading() {
        var state = CompanionAlertState()
        _ = NotificationRules.evaluate(status: status(at: start), settings: NotificationSettings(), lastSmartCare: nil,
                                       now: start, state: &state)
        let now = start + 60
        let notices = NotificationRules.evaluate(
            status: status(disk: 5 * gb, memory: .critical, trash: TrashStatus(state: .measured, bytes: 5 * gb, items: 3),
                           drives: ["usb"], at: now),
            settings: allOn(), lastSmartCare: start - 30 * 86_400, now: now, state: &state)
        #expect(kinds(notices) == [.smartCareReminder, .trashTooLarge, .lowDiskSpace, .lowMemory, .driveConnected])
        #expect(Set(notices.map(\.key)).count == notices.count)
        #expect(NotificationRules.evaluate(
            status: status(disk: 5 * gb, memory: .critical, trash: TrashStatus(state: .measured, bytes: 5 * gb, items: 3),
                           drives: ["usb"], at: now + 60),
            settings: allOn(), lastSmartCare: start - 30 * 86_400, now: now + 60, state: &state).isEmpty)
    }

    @Test func storePersistsOnlySendTimes() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = CompanionAlertStore(roots: fixture.roots)
        store.update { state in
            state.lastSent["trashTooLarge"] = start
            state.knownDriveIDs = ["a"]
            state.memoryElevatedSince = start
        }
        let reloaded = CompanionAlertStore(roots: fixture.roots)
        #expect(reloaded.lastError == nil)
        #expect(reloaded.state.lastSent["trashTooLarge"] == start)
        #expect(reloaded.state.knownDriveIDs == nil)
        #expect(reloaded.state.memoryElevatedSince == nil)
    }

    @Test func corruptStoreIsReportedNotFatal() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.file("~/Library/Application Support/Housekeeping/notifications.json", contents: Data("{oops".utf8))
        let store = CompanionAlertStore(roots: fixture.roots)
        #expect(store.state == CompanionAlertState()) // the file is read on first use (M26 P24)
        #expect(store.lastError != nil)
    }
}

@Suite("Companion policy")
struct CompanionPolicyTests {
    @Test(arguments: [(true, true, true), (true, false, true), (false, true, false), (false, false, true)])
    func dockIconStaysWhenTheMenuBarIconIsOff(showDock: Bool, showMenuBar: Bool, expected: Bool) {
        var settings = AppSettings()
        settings.showDockIcon = showDock
        settings.menuBar.showMenuBarExtra = showMenuBar
        #expect(CompanionPolicy.showsDockIcon(settings) == expected)
    }

    @Test func monitoringOnlyWhileSomethingUsesIt() {
        var settings = AppSettings()
        #expect(CompanionPolicy.needsMonitoring(settings)) // menu-bar icon is on by default
        settings.menuBar.showMenuBarExtra = false
        #expect(!CompanionPolicy.needsMonitoring(settings))
        let switches: [WritableKeyPath<NotificationSettings, Bool>] = [
            \.smartCareReminder, \.trashTooLarge, \.lowDiskSpace, \.lowMemory, \.driveConnected,
        ]
        for keyPath in switches {
            var one = settings
            one.notifications[keyPath: keyPath] = true
            #expect(CompanionPolicy.needsMonitoring(one))
        }
    }
}

@Suite("Menu-bar icon state")
struct MenuBarIconTests {
    let gb: Int64 = 1_000_000_000

    @Test func idleBusyAndAttention() {
        var alerts = NotificationSettings()
        let roomy = DiskStatus(name: "Macintosh HD", total: 1000 * gb, available: 400 * gb)
        let tight = DiskStatus(name: "Macintosh HD", total: 1000 * gb, available: 50 * gb)
        #expect(CompanionPolicy.icon(busy: false, disk: roomy, memory: .normal, trash: nil, alerts: alerts) == .idle)
        #expect(CompanionPolicy.icon(busy: true, disk: roomy, memory: .normal, trash: nil, alerts: alerts) == .busy)
        #expect(CompanionPolicy.icon(busy: false, disk: tight, memory: .normal, trash: nil, alerts: alerts) == .attention)
        #expect(CompanionPolicy.icon(busy: false, disk: roomy, memory: .critical, trash: nil, alerts: alerts) == .attention)
        // The Trash counts only when its alert is on and it is over the threshold.
        let full = TrashStatus(state: .measured, bytes: 3 * gb, items: 9)
        #expect(CompanionPolicy.icon(busy: false, disk: roomy, memory: .normal, trash: full, alerts: alerts) == .idle)
        alerts.trashTooLarge = true
        #expect(CompanionPolicy.icon(busy: false, disk: roomy, memory: .normal, trash: full, alerts: alerts) == .attention)
        // The low-space alert's own threshold counts once that alert is on.
        let roomyish = DiskStatus(name: "Macintosh HD", total: 1000 * gb, available: 200 * gb)
        #expect(CompanionPolicy.icon(busy: false, disk: roomyish, memory: .normal, trash: nil, alerts: alerts) == .idle)
        alerts.lowDiskSpace = true
        alerts.lowDiskThresholdBytes = 300 * gb
        #expect(CompanionPolicy.icon(busy: false, disk: roomyish, memory: .normal, trash: nil, alerts: alerts) == .attention)
        // Busy wins over attention, and nothing known is idle.
        #expect(CompanionPolicy.icon(busy: true, disk: tight, memory: .critical, trash: full, alerts: alerts) == .busy)
        #expect(CompanionPolicy.icon(busy: false, disk: nil, memory: .unknown, trash: nil, alerts: alerts) == .idle)
        #expect(CompanionPolicy.MenuBarIcon.idle.symbol == "house.and.flag")
        #expect(CompanionPolicy.MenuBarIcon.busy.symbol == "house.and.flag.fill")
        #expect(CompanionPolicy.MenuBarIcon.attention.symbol == "house.badge.exclamationmark")
    }
}
