import Foundation
import Testing
@testable import HousekeepingCore

/// M26 P19 bench: 100 checkbox toggles on a 2 000-item result, read the way the review screens read them.
/// `HK_BENCH=1 swift test --filter SelectionBench` prints µs per toggle, before (flatten per read) and after (cached).
@Suite("SelectionBench", .enabled(if: ProcessInfo.processInfo.environment["HK_BENCH"] == "1"))
struct SelectionBenchTests {
    static let groupCount = 4
    static let categoryCount = 20
    static let itemCount = 2_000
    static let toggles = 100

    static func result() -> ModuleResult {
        let groups: [CategoryGroup] = (0..<groupCount).map { index in
            CategoryGroup(id: "g\(index)", title: "Group \(index)", symbol: "folder", summary: "")
        }
        let itemsPerCategory = itemCount / categoryCount
        var categories: [CategoryResult] = []
        categories.reserveCapacity(categoryCount)
        for index in 0..<categoryCount {
            let info = CategoryInfo(id: "c\(index)", group: groups[index % groupCount], title: "Category \(index)",
                                    symbol: "doc", explanation: "", actionable: true)
            let root = URL(fileURLWithPath: "/tmp/bench/c\(index)", isDirectory: true)
            var items: [ScanItem] = []
            items.reserveCapacity(itemsPerCategory)
            for n in 0..<itemsPerCategory {
                let size = Int64(1_000 * (n + 1))
                let risk: Risk = n % 7 == 0 ? .review : .safe
                let item = ScanItem(url: root.appendingPathComponent("item-\(n).bin"), allowedRoot: root,
                                    allocatedSize: size, logicalSize: size,
                                    category: info.id, risk: risk, isDirectory: false, canTrash: n % 11 != 0)
                items.append(item)
            }
            categories.append(CategoryResult(info: info, items: items))
        }
        return ModuleResult(module: .cleanup, categories: categories, startedAt: Date(), finishedAt: Date())
    }

    /// The accessors as they were before M26 P19 (ModuleFlow.swift:160-176, ReviewView.swift:112-161).
    enum Before {
        static func selectedItems(_ result: ModuleResult, _ selection: Set<String>) -> [ScanItem] {
            var seen = Set<String>()
            return result.allItems.filter { $0.canTrash && selection.contains($0.id) && seen.insert($0.id).inserted }
        }
        static func state(_ items: [ScanItem], _ selection: Set<String>) -> Int {
            let actionable = items.filter(\.canTrash)
            let count = actionable.filter { selection.contains($0.id) }.count
            if count == 0 { return 0 }
            return count == actionable.count ? 2 : 1
        }
        /// One body's reads: header + action bar (5× selectedItems, 3× selectedSize), the group and category columns.
        static func readAll(_ result: ModuleResult, _ selection: Set<String>) -> Int64 {
            var total: Int64 = 0
            for _ in 0..<5 { total += Int64(selectedItems(result, selection).count) }
            for _ in 0..<3 { total += selectedItems(result, selection).reduce(0) { $0 + $1.allocatedSize } }
            for group in result.groups {
                let items = result.categories(in: group).flatMap(\.items)
                total += Int64(state(items, selection)) + items.reduce(0) { $0 + $1.allocatedSize }
                total += items.contains(where: \.canTrash) ? 1 : 0
            }
            for category in result.categories {
                total += Int64(state(category.items, selection)) + (category.items.contains(where: \.canTrash) ? 1 : 0)
            }
            return total
        }
    }

    enum After {
        static func readAll(_ index: ResultIndex, _ summary: SelectionSummary, _ result: ModuleResult) -> Int64 {
            var total: Int64 = 0
            for _ in 0..<5 { total += Int64(summary.count) }
            for _ in 0..<3 { total += summary.size }
            for group in result.groups {
                total += Int64(summary.selectedByGroup[group.id] ?? 0) + (index.sizeByGroup[group.id] ?? 0)
                total += (index.actionableByGroup[group.id] ?? 0) > 0 ? 1 : 0
            }
            for category in result.categories {
                total += Int64(summary.selectedByCategory[category.id] ?? 0)
                total += (index.actionableByCategory[category.id] ?? 0) > 0 ? 1 : 0
            }
            return total
        }
    }

    @Test func toggles() {
        let result = Self.result()
        let ids = result.allItems.filter(\.canTrash).map(\.id)
        var selection = Set(result.allItems.filter(\.selected).map(\.id))
        let index = ResultIndex(result)
        var summary = SelectionSummary(index: index, selection: selection)
        var sink: Int64 = 0

        let clock = ContinuousClock()
        let before = clock.measure {
            for n in 0..<Self.toggles {
                let id = ids[(n * 37) % ids.count]
                if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                sink &+= Before.readAll(result, selection)
            }
        }
        summary = SelectionSummary(index: index, selection: selection) // the result (re)loaded: one full pass
        let after = clock.measure {
            for n in 0..<Self.toggles {
                let id = ids[(n * 37) % ids.count]
                let old = selection
                if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                summary = summary.updated(index: index, from: old, to: selection) // the `selection` didSet
                sink &+= After.readAll(index, summary, result)
            }
        }
        let rebuild = clock.measure { for _ in 0..<Self.toggles { sink &+= Int64(ResultIndex(result).listings.count) } }
        func micros(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e12 + Double(d.components.seconds) * 1e6 }
        print("""
            [HK_BENCH P19] \(Self.itemCount) items, \(Self.categoryCount) categories, \(Self.toggles) toggles: \
            before \(micros(before) / Double(Self.toggles)) µs/toggle, after \(micros(after) / Double(Self.toggles)) µs/toggle \
            (result index rebuild \(micros(rebuild) / Double(Self.toggles)) µs) sink=\(sink)
            """)
        #expect(after < before)
        let fresh = SelectionSummary(index: index, selection: selection)
        #expect(fresh.count == summary.count && fresh.size == summary.size)
        #expect(fresh.selectedByCategory == summary.selectedByCategory.filter { $0.value != 0 })
        #expect(fresh.selectedByGroup == summary.selectedByGroup.filter { $0.value != 0 })
        _ = clock
    }
}
