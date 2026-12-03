import Foundation

package enum UtilitiesCatalogue {
    package static let free = ShellDestination.freeDestinations
}

package struct HomeMeasurements {
    package struct CleanupScan {
        package let finishedAt: Date
        package let itemCount: Int
    }

    package let disk: DiskStatus?
    package let measuredTrash: TrashStatus?
    package let cleanup: CleanupScan?

    package init(disk: DiskStatus?, trash: TrashStatus?, cleanup: ModuleResult?) {
        self.disk = disk
        measuredTrash = trash.flatMap { $0.isMeasured ? $0 : nil }
        if let cleanup, !cleanup.isPartial, !cleanup.wasCancelled {
            self.cleanup = CleanupScan(finishedAt: cleanup.finishedAt,
                                       itemCount: cleanup.categories.reduce(0) { $0 + $1.items.count })
        } else {
            self.cleanup = nil
        }
    }
}

extension DiskStatus {
    package func availabilityNote(locale: Locale = .current) -> String {
        DiskSpaceFormat.purgeableNote(self, locale: locale) ?? "May include space macOS can free automatically"
    }
}
