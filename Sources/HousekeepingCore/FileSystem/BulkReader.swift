import Darwin

/// One directory entry as returned by `getattrlistbulk(2)`. Name bytes point into the
/// reader's buffer and are only valid inside the callback.
struct BulkEntry {
    static let typeRegular: UInt32 = 1   // VREG
    static let typeDirectory: UInt32 = 2 // VDIR
    static let typeSymlink: UInt32 = 5   // VLNK

    var namePointer: UnsafeRawPointer?
    var nameLength = 0
    var type: UInt32 = 0
    var device: Int32 = 0
    var modified: Int = 0
    var accessed: Int = 0
    var flags: UInt32 = 0
    var fileID: UInt64 = 0
    var isMountPoint = false
    var linkCount: UInt32 = 1
    var logicalSize: Int64 = 0
    var allocatedSize: Int64 = 0
    var error: UInt32 = 0
    /// `ATTR_CMNEXT_EXT_FLAGS`; only read by a reader made with `sharing: true`.
    var extendedFlags: UInt64 = 0

    var isDirectory: Bool { type == Self.typeDirectory }
    var isSymlink: Bool { type == Self.typeSymlink }
    /// iCloud / File Provider placeholder whose data isn't on disk. Never descend or read.
    var isDataless: Bool { flags & UInt32(SF_DATALESS) != 0 }
    /// APFS says the file may share blocks with another file (a clone), so removing it can free less.
    var mayShareBlocks: Bool { extendedFlags & UInt64(EF_MAY_SHARE_BLOCKS) != 0 }

    var name: String {
        guard let namePointer else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: namePointer, count: nameLength), as: UTF8.self)
    }
}

/// Reads whole directories with `getattrlistbulk`: one syscall returns names, types, flags,
/// sizes and dates for many entries. Not thread-safe; use one reader per thread.
final class BulkReader {
    private let capacity: Int
    private let buffer: UnsafeMutableRawPointer
    private var attributes: attrlist
    private let options: UInt64

    /// - Parameter sharing: also read APFS's extended flags (clone detection). Off for walks that don't need it.
    init(capacity: Int = 256 * 1024, sharing: Bool = false) {
        self.capacity = capacity
        buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
        attributes = Self.makeAttributeList(sharing: sharing)
        options = sharing ? UInt64(FSOPT_ATTR_CMN_EXTENDED) : 0
    }

    deinit { buffer.deallocate() }

    private static func bits<T: BinaryInteger>(_ value: T) -> attrgroup_t { attrgroup_t(truncatingIfNeeded: value) }

    private static func makeAttributeList(sharing: Bool) -> attrlist {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = bits(ATTR_CMN_RETURNED_ATTRS) | bits(ATTR_CMN_NAME) | bits(ATTR_CMN_ERROR)
            | bits(ATTR_CMN_DEVID) | bits(ATTR_CMN_OBJTYPE) | bits(ATTR_CMN_MODTIME)
            | bits(ATTR_CMN_ACCTIME) | bits(ATTR_CMN_FLAGS) | bits(ATTR_CMN_FILEID)
        list.dirattr = bits(ATTR_DIR_MOUNTSTATUS)
        list.fileattr = bits(ATTR_FILE_LINKCOUNT) | bits(ATTR_FILE_TOTALSIZE) | bits(ATTR_FILE_ALLOCSIZE)
        // With FSOPT_ATTR_CMN_EXTENDED the fork group carries the extended common attributes.
        if sharing { list.forkattr = bits(ATTR_CMNEXT_EXT_FLAGS) }
        return list
    }

    /// Calls `body` for every entry of the open directory `fd`. Returns 0 or an errno.
    /// M26 (P3): `shouldStop` is asked before every batch (a batch is the 256 KiB buffer, ~2 000 entries), so a
    /// cancelled walk leaves a million-entry folder within one batch; the result is then `ECANCELED`.
    func forEachEntry(directoryFD fd: Int32, shouldStop: (() -> Bool)? = nil,
                      _ body: (inout BulkEntry) -> Void) -> Int32 {
        while true {
            if let shouldStop, shouldStop() { return ECANCELED }
            let count = getattrlistbulk(fd, &attributes, buffer, capacity, options)
            if count == 0 { return 0 }
            if count < 0 { return errno }
            var cursor = UnsafeRawPointer(buffer)
            for _ in 0..<count {
                let length = Int(cursor.loadUnaligned(as: UInt32.self))
                var entry = Self.parse(cursor)
                body(&entry)
                cursor += length
            }
        }
    }

    /// Field order: length, returned set, error, then common attributes in bit order,
    /// then directory attributes, then file attributes, then extended common attributes. Every field is
    /// 4-byte aligned.
    private static func parse(_ start: UnsafeRawPointer) -> BulkEntry {
        var field = start + MemoryLayout<UInt32>.size
        let returned = field.loadUnaligned(as: attribute_set_t.self)
        field += MemoryLayout<attribute_set_t>.size
        let common = returned.commonattr
        var entry = BulkEntry()

        if common & bits(ATTR_CMN_ERROR) != 0 {
            entry.error = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if common & bits(ATTR_CMN_NAME) != 0 {
            let reference = field.loadUnaligned(as: attrreference_t.self)
            entry.namePointer = field + Int(reference.attr_dataoffset)
            entry.nameLength = max(0, Int(reference.attr_length) - 1) // drop trailing NUL
            field += MemoryLayout<attrreference_t>.size
        }
        if common & bits(ATTR_CMN_DEVID) != 0 {
            entry.device = field.loadUnaligned(as: Int32.self)
            field += 4
        }
        if common & bits(ATTR_CMN_OBJTYPE) != 0 {
            entry.type = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if common & bits(ATTR_CMN_MODTIME) != 0 {
            entry.modified = field.loadUnaligned(as: timespec.self).tv_sec
            field += MemoryLayout<timespec>.size
        }
        if common & bits(ATTR_CMN_ACCTIME) != 0 {
            entry.accessed = field.loadUnaligned(as: timespec.self).tv_sec
            field += MemoryLayout<timespec>.size
        }
        if common & bits(ATTR_CMN_FLAGS) != 0 {
            entry.flags = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if common & bits(ATTR_CMN_FILEID) != 0 {
            entry.fileID = field.loadUnaligned(as: UInt64.self)
            field += 8
        }
        if returned.dirattr & bits(ATTR_DIR_MOUNTSTATUS) != 0 {
            entry.isMountPoint = field.loadUnaligned(as: UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
            field += 4
        }
        let file = returned.fileattr
        if file & bits(ATTR_FILE_LINKCOUNT) != 0 {
            entry.linkCount = field.loadUnaligned(as: UInt32.self)
            field += 4
        }
        if file & bits(ATTR_FILE_TOTALSIZE) != 0 {
            entry.logicalSize = field.loadUnaligned(as: Int64.self)
            field += 8
        }
        if file & bits(ATTR_FILE_ALLOCSIZE) != 0 {
            entry.allocatedSize = field.loadUnaligned(as: Int64.self)
            field += 8
        }
        if returned.forkattr & bits(ATTR_CMNEXT_EXT_FLAGS) != 0 {
            entry.extendedFlags = field.loadUnaligned(as: UInt64.self)
            field += 8
        }
        return entry
    }
}

/// Opens a directory for reading without following symlinks in any path component.
func openDirectoryNoFollow(_ path: String) -> Int32 {
    open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
}

/// Stops this thread from materialising iCloud/File Provider placeholders while scanning.
func disableDatalessMaterialization() {
    _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
}
