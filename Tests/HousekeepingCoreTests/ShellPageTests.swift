import Foundation
import Testing
@testable import HousekeepingCore

@Suite("Home and Utilities presentation")
struct ShellPageTests {
    @Test func opensHomeWithoutLosingTheDefaultScanner() {
        let navigation = ShellNavigation()
        #expect(navigation.destination == .home)
        #expect(navigation.selectedModule == .cleanup)
    }

    @Test func freeCardsFollowTheExistingScannerOrderAndIncludeRecovery() {
        #expect(UtilitiesCatalogue.free == [
            .module(.smartCare), .module(.cleanup), .module(.myClutter), .module(.spaceLens),
            .module(.performance), .module(.applications), .module(.protection), .history,
        ])
        #expect(UtilitiesCatalogue.free == ShellDestination.freeDestinations)
    }

    @Test func absentValuesStayMissingAndUnmeasuredTrashIsNeverCounted() {
        let empty = HomeMeasurements(disk: nil, trash: nil, cleanup: nil)
        #expect(empty.disk == nil)
        #expect(empty.measuredTrash == nil)
        #expect(empty.cleanup == nil)

        for state: TrashStatus.State in [.needsFullDiskAccess, .unavailable("Read failed")] {
            let trash = TrashStatus(state: state, bytes: 900, items: 4)
            let home = HomeMeasurements(disk: nil, trash: trash, cleanup: nil)
            #expect(home.measuredTrash == nil)
        }
    }

    @Test func measuredZeroIsDifferentFromAnAbsentScanOrReading() {
        let date = Date(timeIntervalSince1970: 123)
        let emptyScan = ModuleResult(module: .cleanup, categories: [], startedAt: date, finishedAt: date)
        let trash = TrashStatus(state: .measured)
        let disk = DiskStatus(name: "Startup disk", total: 1_000_000_000, available: 0)
        let home = HomeMeasurements(disk: disk, trash: trash, cleanup: emptyScan)
        #expect(home.disk?.available == 0)
        #expect(home.disk?.availabilityNote() == "May include space macOS can free automatically")
        #expect(home.measuredTrash?.items == 0)
        #expect(home.cleanup?.itemCount == 0)
        #expect(home.cleanup?.finishedAt == date)
    }

    @Test func explainsDiskAvailabilityWhenPurgeableCapacityIsKnown() {
        let disk = DiskStatus(name: "Startup disk", total: 50_000_000_000, available: 10_000_000_000,
                              plainAvailable: 7_000_000_000)
        let home = HomeMeasurements(disk: disk, trash: nil, cleanup: nil)
        let locale = Locale(identifier: "en_US")
        #expect(home.disk?.availabilityNote(locale: locale) == DiskSpaceFormat.purgeableNote(disk, locale: locale))
    }

    @Test func cancelledAndPartialResultsAreNeverPresentedAsCompletedScans() {
        let date = Date(timeIntervalSince1970: 123)
        let cancelled = ModuleResult(module: .cleanup, categories: [], startedAt: date, finishedAt: date,
                                     wasCancelled: true)
        let home = HomeMeasurements(disk: nil, trash: nil, cleanup: cancelled)
        #expect(home.cleanup == nil)

        let group = CategoryGroup(id: "group", title: "Group", symbol: "folder", summary: "")
        let info = CategoryInfo(id: "pending", group: group, title: "Pending", symbol: "clock", explanation: "",
                                actionable: false)
        var category = CategoryResult(info: info, items: [])
        category.isMeasuring = true
        let partial = ModuleResult(module: .cleanup, categories: [category], startedAt: date, finishedAt: date)
        #expect(HomeMeasurements(disk: nil, trash: nil, cleanup: partial).cleanup == nil)
    }
}
