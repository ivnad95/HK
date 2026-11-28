import Darwin
import Foundation

/// Watches a Trash folder while Housekeeper runs and reports apps that newly appear in it.
/// Read-only: it only lists the folder. What to do about it is always the user's decision.
public final class TrashWatcher: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case stopped
        case watching
        /// macOS didn't let Housekeeper read the Trash (Full Disk Access).
        case needsPermission
        case unavailable(String)
    }

    public let folder: URL
    private let queue = DispatchQueue(label: "app.housekeeping.trash-watcher")
    private let onNewApps: @Sendable ([URL]) -> Void
    private let debounce: DispatchTimeInterval
    // Touched only on `queue`.
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var generation = 0

    public init(folder: URL, debounce: DispatchTimeInterval = .milliseconds(400),
                onNewApps: @escaping @Sendable ([URL]) -> Void) {
        self.folder = folder
        self.debounce = debounce
        self.onNewApps = onNewApps
    }

    deinit { source?.cancel() }

    /// Starts watching. Apps already in the Trash are not reported.
    public func start() -> State {
        queue.sync {
            guard source == nil else { return .watching }
            switch appNames() {
            case .failure(let error) where error.code == .EACCES || error.code == .EPERM:
                return .needsPermission
            case .failure(let error):
                return .unavailable(error.localizedDescription)
            case .success(let names):
                known = names
            }
            let fd = open(folder.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else {
                return PathUtils.isPermissionError(errno) ? .needsPermission : .unavailable(String(cString: strerror(errno)))
            }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .link, .rename],
                                                                   queue: queue)
            source.setEventHandler { [weak self] in self?.scheduleCheck() }
            source.setCancelHandler { close(fd) }
            source.resume()
            self.source = source
            return .watching
        }
    }

    public func stop() {
        queue.sync {
            source?.cancel()
            source = nil
        }
    }

    /// Coalesces bursts of events (a drag of several apps) into one report.
    private func scheduleCheck() {
        generation += 1
        let current = generation
        queue.asyncAfter(deadline: .now() + debounce) { [weak self] in
            guard let self, current == self.generation, self.source != nil else { return }
            self.check()
        }
    }

    private func check() {
        guard case .success(let names) = appNames() else { return }
        let added = names.subtracting(known)
        known = names
        guard !added.isEmpty else { return }
        onNewApps(added.sorted().map { folder.appendingPathComponent($0, isDirectory: true) })
    }

    private func appNames() -> Result<Set<String>, POSIXError> {
        DirectoryListing.list(folder).map { entries in
            Set(entries.filter { $0.isDirectory && $0.name.lowercased().hasSuffix(".app") }.map(\.name))
        }
    }
}
