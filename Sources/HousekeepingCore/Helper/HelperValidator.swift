import Darwin
import Foundation

/// Re-validates every request inside the helper, whatever the app already checked. Read-only: it resolves paths,
/// `lstat`s and reads a launchd plist's `Label`, and never changes anything.
///
/// Every move passes the shared `PathGuard` (symlinks resolved first, the deny list, Photos libraries inside folders),
/// built with the *requesting user's* home so their Keychains, Mail, Messages and iCloud Drive stay denied, plus the
/// helper's allow-list of roots and a shape rule per root.
public struct HelperValidator: Sendable {
    public let roots: Roots
    /// The app bundle the helper ships in; never moved.
    public let appBundle: URL?
    /// That app's bundle ID (its data folders are never moved either).
    public let appBundleID: String

    public init(roots: Roots = .system, appBundle: URL?, appBundleID: String = HelperConstants.appIdentifier) {
        self.roots = roots
        self.appBundle = appBundle
        self.appBundleID = appBundleID
    }

    public func validate(_ operation: HelperOperation, for requester: HelperRequester) -> Result<ValidatedOperation, HelperRefusal> {
        switch operation {
        case .status:
            // Answered by `HelperService` before validation; it never reaches the executor.
            return .failure(HelperRefusal("Status requests aren't executed."))
        case .moveToTrash(let path, let allowedRoot):
            return validateMove(path, allowedRoot: allowedRoot, requester: requester).map(ValidatedOperation.move)
        case .restore(let trashed, let original, let allowedRoot):
            return validateRestore(trashed: trashed, original: original, allowedRoot: allowedRoot, requester: requester)
                .map(ValidatedOperation.restore)
        case .flushDNS:
            return .success(.run(HelperCommands.flushDNS))
        case .purgeMemory:
            return .success(.run(HelperCommands.purgeMemory))
        case .reindexSpotlight:
            return .success(.run(HelperCommands.reindexSpotlight))
        case .bootoutAndTrashLaunchDaemon(let label, let plist):
            return validateBootout(label: label, plist: plist, requester: requester)
        case .forgetPackageReceipt(let id):
            guard HelperValidation.isValidReceipt(id) else {
                return .failure(HelperRefusal("That isn't a third-party package receipt ID."))
            }
            return .success(.run([HelperCommands.forget(id)]))
        case .thinLocalSnapshots(let bytes):
            guard HelperValidation.isValidThinAmount(bytes) else {
                return .failure(HelperRefusal("The amount of snapshot space to free is out of range."))
            }
            return .success(.run([HelperCommands.thin(bytes)]))
        case .removeWiFiNetwork(let ssid):
            guard HelperValidation.isValidSSID(ssid) else {
                return .failure(HelperRefusal("That network name can't be passed safely. Remove it in System Settings › Wi-Fi."))
            }
            return .success(.removeWiFi(ssid: ssid))
        }
    }

    // MARK: Moves

    func validateMove(_ path: String, allowedRoot: String, requester: HelperRequester) -> Result<HelperMovePlan, HelperRefusal> {
        guard path.hasPrefix("/") else { return .failure(HelperRefusal("Paths must be absolute.")) }
        guard let root = HelperAllowList.root(for: allowedRoot, roots: roots) else {
            return .failure(HelperRefusal("\(allowedRoot) isn't a folder HouseKeeper's helper may touch."))
        }
        let location: String
        do {
            location = try pathGuard(for: requester).validate(URL(fileURLWithPath: path), within: URL(fileURLWithPath: root.path)).path
        } catch {
            return .failure(HelperRefusal(error.description))
        }
        let plan = HelperMovePlan(location: location, root: root.path, kind: root.kind)
        if let problem = shapeProblem(parent: plan.parent, name: plan.name, root: root, existing: location) {
            return .failure(HelperRefusal(problem))
        }
        return .success(plan)
    }

    /// Each root holds one kind of item at a known depth; anything else is refused.
    private func shapeProblem(parent: String, name: String, root: (path: String, kind: HelperRootKind),
                              existing: String?) -> String? {
        let type = existing.flatMap(HelperValidation.fileType)
        switch root.kind {
        case .files:
            guard parent == root.path else { return "Only items directly inside \(root.path) are handled." }
        case .launchDaemons, .launchAgents:
            guard parent == root.path, name.hasSuffix(".plist"), name.count > 6 else {
                return "Only launchd plists directly inside \(root.path) are handled."
            }
            if existing != nil, type != S_IFREG { return "A launchd item must be a plain file." }
        case .applications:
            guard HelperValidation.isApp(name), PathUtils.isInside(parent, root.path) else {
                return "Only app bundles in \(root.path) are handled."
            }
            let between = parent.dropFirst(root.path.count).split(separator: "/")
            if between.contains(where: { HelperValidation.isApp(String($0)) }) { return "That is inside another app." }
            if existing != nil, type != S_IFDIR { return "An app must be a bundle folder." }
        }
        if PathGuard.isPhotosLibrary(name) { return "Photos libraries are never touched." }
        if let appBundle, PathUtils.join(parent, name) == PathUtils.resolvePartially(appBundle.path) {
            return "HouseKeeper never moves itself."
        }
        return nil
    }

    // MARK: Put back

    func validateRestore(trashed: String, original: String, allowedRoot: String,
                         requester: HelperRequester) -> Result<HelperRestorePlan, HelperRefusal> {
        guard trashed.hasPrefix("/"), original.hasPrefix("/") else { return .failure(HelperRefusal("Paths must be absolute.")) }
        guard let root = HelperAllowList.root(for: allowedRoot, roots: roots) else {
            return .failure(HelperRefusal("\(allowedRoot) isn't a folder HouseKeeper's helper may touch."))
        }
        let trashPath = PathUtils.normalize(requester.trash.path)
        guard PathUtils.realPath(trashPath) == trashPath else { return .failure(HelperRefusal("Your \(TrashWording.name) folder can't be found.")) }
        guard let item = PathUtils.location(trashed), (item as NSString).deletingLastPathComponent == trashPath,
              PathUtils.lstatError(item) == 0 else {
            return .failure(HelperRefusal("It's no longer in the \(TrashWording.name)."))
        }
        let logical = PathUtils.normalize(original)
        let name = (logical as NSString).lastPathComponent
        guard !name.isEmpty, name != "/" else { return .failure(HelperRefusal("That isn't a place to put something back.")) }
        guard let parent = PathUtils.realPath((logical as NSString).deletingLastPathComponent),
              PathUtils.isDirectory(parent) else {
            return .failure(HelperRefusal("The original folder no longer exists."))
        }
        let destination = PathUtils.join(parent, name)
        guard PathUtils.isStrictlyInside(destination, root.path) else {
            return .failure(HelperRefusal("The original location is outside \(root.path)."))
        }
        guard PathUtils.lstatError(destination) == ENOENT else {
            return .failure(HelperRefusal("Something else is already at the original location."))
        }
        let guardObj = pathGuard(for: requester)
        do {
            if parent != root.path {
                try guardObj.checkDenyRules(parent, includeAncestors: false)
            }
            try guardObj.checkDenyRules(destination)
        } catch {
            return .failure(HelperRefusal(error.description))
        }
        if let problem = shapeProblem(parent: parent, name: name, root: root, existing: nil) {
            return .failure(HelperRefusal(problem))
        }
        return .success(HelperRestorePlan(trashed: item, destination: destination, root: root.path, kind: root.kind))
    }

    // MARK: launchd

    func validateBootout(label: String, plist: String, requester: HelperRequester) -> Result<ValidatedOperation, HelperRefusal> {
        guard HelperValidation.isValidLabel(label) else { return .failure(HelperRefusal("That isn't a valid launchd label.")) }
        guard !ComponentMatcher.isAppleNamespace(label) else { return .failure(HelperRefusal("macOS's own jobs are never touched.")) }
        guard plist.hasPrefix("/"), let folder = PathUtils.realPath((PathUtils.normalize(plist) as NSString).deletingLastPathComponent),
              let root = HelperAllowList.entries.lazy
                .filter({ $0.kind == .launchDaemons || $0.kind == .launchAgents })
                .compactMap({ HelperAllowList.root(for: self.roots.path($0.path).path, roots: self.roots) })
                .first(where: { $0.path == folder }) else {
            return .failure(HelperRefusal("Only plists in /Library/LaunchDaemons or /Library/LaunchAgents are handled."))
        }
        let plan: HelperMovePlan
        switch validateMove(plist, allowedRoot: root.path, requester: requester) {
        case .success(let accepted): plan = accepted
        case .failure(let refusal): return .failure(refusal)
        }
        guard let data = Self.readSmall(plan.location),
              let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              dictionary["Label"] as? String == label else {
            return .failure(HelperRefusal("The plist's Label doesn't match \(label)."))
        }
        let target = root.kind == .launchDaemons ? "system/\(label)" : "gui/\(requester.uid)/\(label)"
        return .success(.bootoutAndTrash(target: target, plan: plan))
    }

    /// Reads a plain file of at most 1 MB without following a symlink.
    static func readSmall(_ path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard let data = try? handle.read(upToCount: 1_048_577), data.count <= 1_048_576 else { return nil }
        return data
    }

    func pathGuard(for requester: HelperRequester) -> PathGuard {
        PathGuard(roots: Roots(root: roots.root, home: requester.home, isOverridden: roots.isOverridden),
                  appBundle: appBundle, bundleID: appBundleID)
    }
}
