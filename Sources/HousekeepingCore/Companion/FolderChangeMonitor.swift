import Darwin
import Foundation

/// Calls back (debounced) when a folder's direct contents change. Read-only: it opens the folder
/// with `O_EVTONLY` and never lists or touches anything itself.
public final class FolderChangeMonitor: @unchecked Sendable {
    public enum StartResult: Equatable, Sendable {
        case watching
        case needsPermission
        case unavailable(String)
    }

    public let folder: URL
    private let debounce: DispatchTimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "app.housekeeping.folder-monitor")
    // Touched only on `queue`.
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0

    public init(folder: URL, debounce: DispatchTimeInterval = .seconds(2), onChange: @escaping @Sendable () -> Void) {
        self.folder = folder
        self.debounce = debounce
        self.onChange = onChange
    }

    deinit { source?.cancel() }

    public func start() -> StartResult {
        queue.sync {
            guard source == nil else { return .watching }
            let fd = open(folder.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else {
                let code = errno
                if PathUtils.isPermissionError(code) { return .needsPermission }
                return .unavailable(String(cString: strerror(code)))
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .link, .rename, .delete, .extend], queue: queue)
            source.setEventHandler { [weak self] in self?.schedule() }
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

    public var isWatching: Bool { queue.sync { source != nil } }

    /// Coalesces a burst of events (emptying the Trash, dragging many files) into one callback.
    private func schedule() {
        generation += 1
        let current = generation
        queue.asyncAfter(deadline: .now() + debounce) { [weak self] in
            guard let self, current == self.generation, self.source != nil else { return }
            self.onChange()
        }
    }
}
