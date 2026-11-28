import Foundation

/// Turns the walker threads' flat outputs into `SpaceStorage` with rolled-up sizes.
enum SpaceTreeBuilder {
    typealias Record = SpaceStorage.Record

    static func build(rootURL: URL, rootName: String, rootModified: UInt32, outputs: [WalkOutput],
                      folderCount: Int, stats: SpaceScanStats) -> SpaceTree {
        // Folder IDs are 0..<folderCount; file nodes follow.
        var fileNodeTotal = 0
        for output in outputs {
            for folder in output.folders {
                fileNodeTotal += Int(folder.keptFiles) + (folder.fileCount > Int32(folder.keptFiles) ? 1 : 0)
            }
        }
        var notScanned = Record()
        notScanned.status = SpaceNode.Status.notScanned.rawValue
        notScanned.incomplete = 1
        // P8: reserve before filling, so the folder prefix isn't moved once the file nodes need room.
        var records: [Record] = []
        records.reserveCapacity(folderCount + fileNodeTotal)
        records.append(contentsOf: repeatElement(notScanned, count: folderCount))
        records[0].modified = rootModified

        for (arena, output) in outputs.enumerated() {
            for folder in output.folders {
                let id = Int(folder.id)
                records[id].status = folder.status
                records[id].incomplete = folder.status == SpaceNode.Status.complete.rawValue ? 0 : 1
                records[id].size = folder.ownSize
                records[id].fileCount = folder.fileCount
                records[id].firstFolder = folder.firstSubfolderID
                records[id].folderCount = folder.subfolders
                records[id].firstFile = Int32(records.count)
                records[id].cloudOnly = folder.hasCloudOnly

                var keptSize: Int64 = 0
                for entry in output.entries[folder.entriesStart..<(folder.entriesStart + Int(folder.keptFiles))] {
                    var file = Record()
                    file.parent = folder.id
                    file.nameArena = UInt16(arena)
                    file.nameOffset = entry.nameOffset
                    file.nameLength = entry.nameLength
                    file.modified = entry.modified
                    file.size = entry.size
                    file.fileCount = 1
                    file.kind = SpaceNode.Kind.file.rawValue
                    records.append(file)
                    keptSize += entry.size
                }
                if folder.fileCount > Int32(folder.keptFiles) {
                    var folded = Record()
                    folded.parent = folder.id
                    folded.size = folder.ownSize - keptSize
                    folded.fileCount = folder.fileCount - Int32(folder.keptFiles)
                    folded.kind = SpaceNode.Kind.smallerFiles.rawValue
                    records.append(folded)
                }
                records[id].fileNodes = UInt16(records.count - Int(records[id].firstFile))

                let subfolderStart = folder.entriesStart + Int(folder.keptFiles)
                for offset in 0..<Int(folder.subfolders) {
                    let entry = output.entries[subfolderStart + offset]
                    let child = Int(folder.firstSubfolderID) + offset
                    records[child].parent = folder.id
                    records[child].nameArena = UInt16(arena)
                    records[child].nameOffset = entry.nameOffset
                    records[child].nameLength = entry.nameLength
                    records[child].modified = entry.modified
                    records[child].photos = entry.photos
                }
            }
        }

        // Roll up: a child's ID is always greater than its parent's, so in descending order
        // every folder is complete before it is added to its parent.
        for id in stride(from: folderCount - 1, through: 1, by: -1) {
            let child = records[id]
            let parent = Int(child.parent)
            guard parent >= 0 else { continue }
            records[parent].size += child.size
            records[parent].fileCount += child.fileCount
            records[parent].incomplete += child.incomplete
            if child.photos { records[parent].photos = true }
            if child.cloudOnly { records[parent].cloudOnly = true }
        }
        let storage = SpaceStorage(records: records, arenas: outputs.map(\.arena), rootName: rootName)
        return SpaceTree(rootURL: rootURL, storage: storage, stats: stats)
    }
}

extension SpaceTree {
    func withDuration(_ seconds: TimeInterval) -> SpaceTree {
        var stats = self.stats
        stats.duration = seconds
        return SpaceTree(rootURL: rootURL, storage: storage, stats: stats)
    }
}
