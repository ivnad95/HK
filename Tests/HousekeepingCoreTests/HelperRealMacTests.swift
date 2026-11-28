import Darwin
import Foundation
import Testing
@testable import HousekeepingCore

/// Read-only checks against the real Mac, opt-in: `HK_REAL_SCAN=1 swift test --filter HelperRealMac`.
/// Only the validator (realpath, lstat, reading launchd plists) and the Cleanup scan run; nothing is moved or executed,
/// and no helper is involved.
@Suite("HelperRealMac", .enabled(if: ProcessInfo.processInfo.environment["HK_REAL_SCAN"] == "1"))
struct HelperRealMacTests {
    var me: HelperRequester {
        HelperRequester(uid: getuid(), home: URL(fileURLWithPath: PathUtils.realPath(NSHomeDirectory()) ?? NSHomeDirectory()))
    }

    @Test func validatorOnRealSystemFolders() throws {
        let validator = HelperValidator(roots: .system, appBundle: nil)
        let clock = ContinuousClock()
        var accepted = 0, refused = 0, needsHelper = 0
        var reasons: [String: Int] = [:]
        let elapsed = clock.measure {
            for root in ["/Library/Caches", "/Library/Logs", "/private/var/log", "/Applications"] {
                guard let entries = try? DirectoryListing.list(URL(fileURLWithPath: root)).get() else { continue }
                for entry in entries {
                    switch validator.validate(.moveToTrash(path: entry.url.path, allowedRoot: root), for: me) {
                    case .success:
                        accepted += 1
                        if HelperAllowList.needsPrivilege(entry.url.path) { needsHelper += 1 }
                    case .failure(let refusal):
                        refused += 1
                        reasons[String(refusal.reason.prefix(60)), default: 0] += 1
                    }
                }
            }
        }
        print("HELPER validator (read-only): \(accepted) accepted, \(refused) refused, \(needsHelper) need the helper, in \(elapsed)")
        for (reason, count) in reasons.sorted(by: { $0.value > $1.value }).prefix(6) { print("  refused ×\(count): \(reason)") }
        // Protected system locations are refused even when named as their own root.
        for (path, root) in [("/System/Library", "/System"), ("/usr/bin", "/usr"), ("/private/var/db/receipts", "/private/var/db")] {
            #expect(validator.validate(.moveToTrash(path: path, allowedRoot: root), for: me).isRefused)
        }
    }

    @Test func launchdLabelsOnThisMac() {
        let validator = HelperValidator(roots: .system, appBundle: nil)
        var accepted = 0, refused = 0
        for folder in ["/Library/LaunchDaemons", "/Library/LaunchAgents"] {
            for entry in (try? DirectoryListing.list(URL(fileURLWithPath: folder)).get()) ?? [] where entry.name.hasSuffix(".plist") {
                let label = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: entry.url), format: nil)
                             as? [String: Any])?["Label"] as? String ?? ""
                if case .success = validator.validate(.bootoutAndTrashLaunchDaemon(label: label, plist: entry.url.path), for: me) {
                    accepted += 1
                } else {
                    refused += 1
                }
            }
        }
        print("HELPER launchd plists (read-only validation): \(accepted) accepted, \(refused) refused")
    }

    @Test func cleanupWithTheHelperOn() async {
        let clock = ContinuousClock()
        var result: ModuleResult?
        let elapsed = await clock.measure { result = await CleanupScanner(roots: .system, privileged: true).scan() }
        for id in ["systemCaches", "systemLogs"] {
            guard let category = result?.categories.first(where: { $0.id == id }) else { continue }
            let movable = category.items.filter(\.canTrash)
            print("HELPER cleanup \(id): \(category.items.count) items, \(movable.count) movable, "
                  + ByteCountFormatter.string(fromByteCount: category.totalSize, countStyle: .file)
                  + ", preselected \(category.items.filter(\.selected).count)")
            #expect(category.items.allSatisfy { !$0.selected })
        }
        print("HELPER cleanup full scan (privileged): \(elapsed)")
    }

    /// M14: the uninstaller's pre-flight over every app in the real /Applications, read-only (path guard without the
    /// descendant walk, lstat, access). The helper route is empty, so nothing is sent; the ledger file is never written
    /// because nothing moves.
    @Test func uninstallPreflightOnRealApplications() {
        let trash = TrashService(pathGuard: PathGuard(roots: .system, appBundle: nil),
                                 ledger: TrashLedger(fileURL: FileManager.default.temporaryDirectory
                                     .appendingPathComponent("hk-m14h-unused-\(UUID().uuidString).json")))
        let clock = ContinuousClock()
        var listing = AppListing(apps: [])
        let listed = clock.measure { listing = AppLister(roots: .system).list() }
        let plans = listing.apps.compactMap { UninstallPlan(app: $0, components: [], selected: []) }
        var check: UninstallPreflight?
        let checked = clock.measure { check = UninstallPreflight.check(plans, trash: trash) }
        guard let check else { return }
        let direct = check.apps.filter { $0.bundle.route == .direct }.count
        let waiting = check.waitingForHelper
        print("HELPER uninstall pre-flight (read-only): \(plans.count) apps in \(checked) (listing \(listed)): "
              + "\(direct) direct, \(waiting.count) need the helper, \(check.blocked.count) blocked; helper \(check.helper)")
        print("  need the helper: \(waiting.prefix(12).map(\.plan.app.name).joined(separator: ", "))")
        #expect(check.apps.count == plans.count)
        if !waiting.isEmpty { #expect(check.helper == .unavailable(UninstallPreflight.helperOff)) }
    }
}
