import Foundation
import Testing
@testable import HousekeepingCore

/// Shared helpers for the Smart Care tests. Paths live inside a `Fixture` temp tree.
enum SmartCareTest {
    static func item(_ url: URL, root: URL, category: String = "x", size: Int64 = 1_000, risk: Risk = .safe,
                     canTrash: Bool = true, isDirectory: Bool = false, owner: String? = nil) -> ScanItem {
        ScanItem(url: url, allowedRoot: root, allocatedSize: size, logicalSize: size, category: category,
                 ownerBundleID: owner, risk: risk, isDirectory: isDirectory, canTrash: canTrash)
    }

    static func category(_ id: String, _ items: [ScanItem], need: PermissionNeed? = nil,
                         actionable: Bool = true) -> CategoryResult {
        let group = CategoryGroup(id: "g", title: "Group", symbol: "folder", summary: "")
        let info = CategoryInfo(id: id, group: group, title: id.capitalized, symbol: "folder",
                                explanation: "Test category.", actionable: actionable)
        return CategoryResult(info: info, items: items, needsPermission: need)
    }

    static func combine(_ outputs: [SmartCarePart: SmartCarePartResult], ignore: [IgnoreRule] = []) -> SmartCareCombiner.Output {
        SmartCareCombiner.combine(outputs, ignore: ignore, startedAt: Date(), finishedAt: Date())
    }

    /// Sources that return fixed results and never touch the disk.
    static func stubs(_ results: [SmartCarePart: SmartCarePartResult] = [:],
                      calls: CallLog? = nil) -> SmartCareSources {
        func source(_ part: SmartCarePart) -> SmartCareSources.Source {
            { rules, _ in
                calls?.add(part, rules)
                return results[part] ?? SmartCarePartResult()
            }
        }
        return SmartCareSources(cleanup: source(.cleanup), duplicates: source(.duplicates), leftovers: source(.leftovers),
                                privacy: source(.privacy), startup: source(.startup))
    }
}

/// Records which parts ran and with which ignore rules.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(SmartCarePart, [IgnoreRule])] = []
    func add(_ part: SmartCarePart, _ rules: [IgnoreRule]) { lock.withLock { recorded.append((part, rules)) } }
    var parts: Set<SmartCarePart> { lock.withLock { Set(recorded.map(\.0)) } }
    func rules(_ part: SmartCarePart) -> [IgnoreRule] { lock.withLock { recorded.first { $0.0 == part }?.1 ?? [] } }
}

@Suite("SmartCareCombiner")
struct SmartCareCombinerTests {
    @Test func samePathFromTwoPartsIsListedOnceWithTheCarefulVerdict() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let caches = try fixture.dir("~/Library/Caches")
        let gone = try fixture.dir("~/Library/Caches/com.gone.tool")
        let cleanup = SmartCareTest.item(gone, root: caches, category: "userCaches", size: 4_000, isDirectory: true)
        let leftover = SmartCareTest.item(gone, root: caches, category: "leftoverCaches", size: 4_000, risk: .review,
                                          isDirectory: true)
        #expect(cleanup.selected)
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("userCaches", [cleanup])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("leftoverCaches", [leftover])]),
        ])
        let items = output.result.allItems
        #expect(items.count == 1)
        #expect(output.result.totalSize == 4_000)
        #expect(output.merged == 1)
        let kept = try #require(items.first)
        #expect(kept.category == "cleanup.userCaches")
        #expect(kept.risk == .review && !kept.selected)
        #expect(kept.detail?.contains("Also found by App Leftovers") == true)
        // The emptied Leftovers category isn't listed.
        #expect(output.result.categories.map(\.id) == ["cleanup.userCaches"])
    }

    @Test func sameFileThroughASymlinkedFolderCountsOnce() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let file = try fixture.file("~/Real/Downloads/Tool.dmg", bytes: 10)
        let link = try fixture.symlink("~/Linked", to: fixture.resolve("~/Real").path)
        let viaLink = link.appendingPathComponent("Downloads/Tool.dmg")
        let output = SmartCareTest.combine([
            .duplicates: SmartCarePartResult(categories: [SmartCareTest.category("dupes.archives", [
                SmartCareTest.item(file, root: fixture.home, size: 10)])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("installerImages", [
                SmartCareTest.item(viaLink, root: link.appendingPathComponent("Downloads"), size: 10)])]),
        ])
        #expect(output.result.allItems.count == 1)
        #expect(output.result.allItems.first?.url == file)
        #expect(output.result.totalSize == 10)
    }

    @Test(arguments: [true, false])
    func itemsInsideAnotherItemAreDropped(ancestorFromCleanup: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let support = try fixture.dir("~/Library/Application Support")
        let folder = try fixture.dir("~/Library/Application Support/com.gone.app")
        let inner = try fixture.dir("~/Library/Application Support/com.gone.app/Cache")
        let outer = SmartCareTest.item(folder, root: support, size: 10_000, risk: .review, isDirectory: true)
        let nested = SmartCareTest.item(inner, root: folder, size: 3_000, isDirectory: true)
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("a", [ancestorFromCleanup ? outer : nested])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("b", [ancestorFromCleanup ? nested : outer])]),
        ])
        #expect(output.result.allItems.map(\.url) == [folder])
        #expect(output.result.totalSize == 10_000)
        #expect(output.nested == 1)
        // The folder is review-only, so the safe nested cache isn't preselected through it either.
        #expect(output.result.allItems.allSatisfy { !$0.selected })
    }

    @Test func siblingsSharingANamePrefixAreNotNested() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let caches = try fixture.dir("~/Library/Caches")
        let app = try fixture.dir("~/Library/Caches/com.app")
        let helper = try fixture.dir("~/Library/Caches/com.app.helper")
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("userCaches", [
                SmartCareTest.item(app, root: caches, size: 100, isDirectory: true),
                SmartCareTest.item(helper, root: caches, size: 50, isDirectory: true)])]),
        ])
        #expect(output.result.allItems.count == 2)
        #expect(output.nested == 0)
        #expect(output.result.totalSize == 150)
    }

    @Test func categoryIDsArePrefixedAndUniquePerPart() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try fixture.dir("~/Library")
        let a = SmartCareTest.item(root.appendingPathComponent("a"), root: root, category: "caches")
        let b = SmartCareTest.item(root.appendingPathComponent("b"), root: root, category: "caches")
        let c = SmartCareTest.item(fixture.home.appendingPathComponent("c"), root: fixture.home, category: "caches")
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("caches", [a])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("caches", [b])]),
            .duplicates: SmartCarePartResult(categories: [SmartCareTest.category("caches", [c])]),
        ])
        let ids = output.result.categories.map(\.id)
        #expect(ids == ["cleanup.caches", "duplicates.caches", "leftovers.caches"])
        #expect(Set(ids).count == ids.count)
        #expect(output.result.groups.map(\.id) == ["smartCare.cleanup", "smartCare.duplicates", "smartCare.leftovers"])
        for category in output.result.categories {
            #expect(category.items.allSatisfy { $0.category == category.id })
        }
        #expect(output.result.module == .smartCare)
    }

    @Test func preselectsOnlySafeSelectedItems() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try fixture.dir("~/Library/Caches")
        let safe = SmartCareTest.item(root.appendingPathComponent("safe"), root: root)
        let review = SmartCareTest.item(root.appendingPathComponent("review"), root: root, risk: .review)
        let listOnly = SmartCareTest.item(root.appendingPathComponent("listed"), root: root, canTrash: false)
        var notRecommended = SmartCareTest.item(root.appendingPathComponent("chosen-later"), root: root)
        notRecommended.selected = false
        var forced = SmartCareTest.item(root.appendingPathComponent("forced"), root: root, risk: .review)
        forced.selected = true // a scanner bug must not slip a risky item into the preselection
        let risky = SmartCareTest.item(fixture.home.appendingPathComponent("backup"), root: fixture.home, risk: .review)
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [
                SmartCareTest.category("mixed", [safe, review, listOnly, notRecommended, forced]),
                SmartCareTest.category("risky", [risky]),
            ]),
        ])
        let selected = Set(output.result.allItems.filter(\.selected).map(\.url.lastPathComponent))
        #expect(selected == ["safe"])
        let riskyCategory = try #require(output.result.categories.first { $0.id == "cleanup.risky" })
        #expect(riskyCategory.items.allSatisfy { !$0.selected })
    }

    @Test func itemsKeepTheirOwnAllowedRoot() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let caches = try fixture.dir("~/Library/Caches")
        let downloads = try fixture.dir("~/Downloads")
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("c", [
                SmartCareTest.item(caches.appendingPathComponent("x"), root: caches)])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("l", [
                SmartCareTest.item(downloads.appendingPathComponent("y.dmg"), root: downloads)])]),
        ])
        let roots = Dictionary(uniqueKeysWithValues: output.result.allItems.map { ($0.url.lastPathComponent, $0.allowedRoot) })
        #expect(roots["x"] == caches)
        #expect(roots["y.dmg"] == downloads)
    }

    @Test func insightPartsNeverAddRemovableItems() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let root = try fixture.dir("~/Library")
        let stray = SmartCareTest.category("traces", [SmartCareTest.item(root.appendingPathComponent("History.db"), root: root)])
        let output = SmartCareTest.combine([
            .privacy: SmartCarePartResult(categories: [stray], privacy: PrivacyInsight()),
            .startup: SmartCarePartResult(categories: [stray], startup: StartupInsight()),
        ])
        #expect(output.result.categories.isEmpty)
    }

    @Test func emptyCategoriesAreDroppedButAccessNeedsStay() throws {
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [
                SmartCareTest.category("empty", []),
                SmartCareTest.category("mail", [], need: .fullDiskAccess),
                SmartCareTest.category("rootOnly", [], need: .administrator),
            ], needsFullDiskAccess: true),
        ])
        #expect(output.result.categories.map(\.id) == ["cleanup.mail"])
        #expect(output.result.categories.first?.needsPermission == .fullDiskAccess)
    }

    @Test func ignoreRulesApplyPerModuleAndFromSmartCare() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let caches = try fixture.dir("~/Library/Caches")
        let a = caches.appendingPathComponent("com.a")
        let b = caches.appendingPathComponent("com.b")
        let rules = [IgnoreRule(module: .cleanup, target: .pathPrefix(a.path)),
                     IgnoreRule(module: .smartCare, target: .pathPrefix(b.path))]
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("c", [
                SmartCareTest.item(a, root: caches), SmartCareTest.item(b, root: caches)])]),
            .leftovers: SmartCarePartResult(categories: [SmartCareTest.category("l", [
                SmartCareTest.item(a, root: caches, risk: .review), SmartCareTest.item(b, root: caches, risk: .review)])]),
        ], ignore: rules)
        // The Cleanup rule hides com.a from Cleanup only; the Smart Care rule hides com.b everywhere.
        #expect(output.result.allItems.map(\.url) == [a])
        #expect(output.result.allItems.first?.category == "leftovers.l")

        let forLeftovers = SmartCareCombiner.rules(for: .leftovers, from: rules)
        #expect(forLeftovers == [IgnoreRule(module: .applications, target: .pathPrefix(b.path))])
        let forCleanup = SmartCareCombiner.rules(for: .cleanup, from: rules)
        #expect(Set(forCleanup) == [rules[0], IgnoreRule(module: .cleanup, target: .pathPrefix(b.path))])
    }

    @Test func duplicateSetsFollowTheCombinedItemIDs() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let keeper = try fixture.file("~/Real/Desktop/Tool.dmg", bytes: 10)
        let copy = try fixture.file("~/Real/Downloads/Tool.dmg", bytes: 10)
        let link = try fixture.symlink("~/Linked", to: fixture.resolve("~/Real").path)
        let copyViaLink = link.appendingPathComponent("Downloads/Tool.dmg")
        let set = ClutterSet(id: "dupes:" + keeper.path, kind: .duplicates, category: "dupes.archives",
                             members: [keeper.path, copy.path], newest: Date(), reclaimable: 10, title: "Tool.dmg · 2 copies")
        // Cleanup comes first in part order, so its spelling of the copy's path becomes the item ID.
        let output = SmartCareTest.combine([
            .cleanup: SmartCarePartResult(categories: [SmartCareTest.category("c", [
                SmartCareTest.item(copyViaLink, root: link)])]),
            .duplicates: SmartCarePartResult(categories: [SmartCareTest.category("dupes.archives", [
                SmartCareTest.item(keeper, root: fixture.home, risk: .review),
                SmartCareTest.item(copy, root: fixture.home)])], sets: [set]),
        ])
        let remapped = try #require(output.sets.first)
        #expect(remapped.members == [keeper.path, copyViaLink.path])
        #expect(remapped.category == "duplicates.dupes.archives")
        let ids = Set(output.result.allItems.map(\.id))
        #expect(remapped.members.allSatisfy(ids.contains))
    }
}
