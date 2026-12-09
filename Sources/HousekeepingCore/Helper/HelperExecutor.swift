import Darwin
import Foundation
import os

let helperLog = Logger(subsystem: "app.housekeeping.helper", category: "helper")

/// Carries out an operation the validator accepted. The live executor is `HelperExecutor`; XPC tests use a stub.
public protocol HelperExecuting: Sendable {
    func execute(_ operation: ValidatedOperation, for requester: HelperRequester) async -> HelperReply
}

/// The real work: commands through `CommandRunning` (argv, never a shell), moves through `HelperTrashMover`.
public struct HelperExecutor: HelperExecuting {
    public let runner: any CommandRunning
    public let moves: HelperMoveStore

    public init(runner: any CommandRunning, moves: HelperMoveStore) {
        self.runner = runner
        self.moves = moves
    }

    public func execute(_ operation: ValidatedOperation, for requester: HelperRequester) async -> HelperReply {
        switch operation {
        case .run(let commands):
            return await run(commands)
        case .move(let plan):
            return move(plan, requester: requester, done: "Moved to the \(TrashWording.name).")
        case .restore(let plan):
            return restore(plan, requester: requester)
        case .removeWiFi(let ssid):
            return await removeWiFi(ssid)
        case .bootoutAndTrash(let target, let plan):
            if let problem = moves.prepareForMove() {
                return .failed(problem)
            }
            // Capture the validated plist identity before running `launchctl bootout` so a swap during bootout is refused.
            let label = String(target.split(separator: "/").last ?? "")
            var info = stat()
            guard lstat(plan.location, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  let data = HelperValidator.readSmall(plan.location),
                  let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  dict["Label"] as? String == label else {
                return .refused("The plist changed before it could be stopped; nothing was moved.")
            }
            let identity = (UInt64(info.st_dev), UInt64(info.st_ino))
            // Not loaded is fine: the plist still goes to the Trash.
            let bootout = await run([HelperCommands.bootout(target)])
            let note = bootout.succeeded ? "Stopped and moved to the \(TrashWording.name)." : "Wasn't running; moved to the \(TrashWording.name)."
            return move(plan, expectedIdentity: identity, verifyStore: false, requester: requester, done: note)
        }
    }

    // MARK: Commands

    func run(_ commands: [SystemCommand]) async -> HelperReply {
        var output: [String] = []
        for command in commands {
            do {
                let result = try await runner.run(command.executable, command.arguments)
                guard result.succeeded else {
                    let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    return .failed(message.isEmpty ? "\(command.executable) failed (status \(result.status))." : message)
                }
                output.append(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                return .failed(error.description)
            }
        }
        return .ok(output.filter { !$0.isEmpty }.joined(separator: "\n"))
    }

    /// Finds the Wi-Fi device itself and removes the network only if it is in that device's saved list.
    func removeWiFi(_ ssid: String) async -> HelperReply {
        let ports = try? await runner.run(WiFiScanner.networksetup, ["-listallhardwareports"])
        guard let ports, ports.succeeded, let device = WiFiScanner.parseHardwarePorts(ports.stdout),
              device.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), !device.isEmpty else {
            return .failed("This Mac's Wi-Fi interface couldn't be found.")
        }
        let saved = try? await runner.run(WiFiScanner.networksetup, ["-listpreferredwirelessnetworks", device])
        guard let saved, saved.succeeded else { return .failed("The list of saved networks couldn't be read.") }
        guard WiFiScanner.parsePreferred(saved.stdout).contains(ssid) else {
            return .refused("That network isn't saved on this Mac.")
        }
        return await run([HelperCommands.removeWiFi(device: device, ssid: ssid)])
    }

    // MARK: Moves

    func move(_ plan: HelperMovePlan, expectedIdentity: (device: UInt64, inode: UInt64)? = nil,
              verifyStore: Bool = true, requester: HelperRequester, done: String) -> HelperReply {
        if verifyStore, let problem = moves.prepareForMove() {
            return .failed(problem)
        }
        var info = stat()
        guard lstat(plan.location, &info) == 0 else { return .failed("\(plan.name) is no longer there.") }
        let type = info.st_mode & S_IFMT
        let identity = expectedIdentity ?? (UInt64(info.st_dev), UInt64(info.st_ino))
        if plan.kind == .files, type == S_IFLNK {
            guard let target = PathUtils.realPath(plan.location), PathUtils.isStrictlyInside(target, plan.root) else {
                return .refused("\(plan.name) changed since it was checked; nothing was moved.")
            }
        }
        let expected: mode_t = plan.kind == .files ? type : (plan.kind == .applications ? S_IFDIR : S_IFREG)
        let bytes: Int64
        if type == S_IFDIR {
            var walker = FileWalker()
            walker.directoryFilter = { name, _ in PathGuard.isPhotosLibrary(name) ? .stop : .descend }
            let state = walker.run([URL(fileURLWithPath: plan.location)])
            if state.wasStopped { return .refused("Protected location (contains a Photos library): \(plan.location)") }
            let totals = state.totals[0]
            guard totals.rootError == 0, totals.unreadable == 0,
                  totals.datalessSkipped == 0, totals.mountsSkipped == 0 else {
                return .refused("Couldn't check every folder for protected libraries; nothing was moved.")
            }
            bytes = totals.allocated
        } else {
            bytes = FileWalker().measure(URL(fileURLWithPath: plan.location)).allocated
        }
        switch HelperTrashMover.moveToTrash(plan, expectedType: expected, expectedIdentity: identity, requester: requester) {
        case .failure(let failure):
            return .failed(failure.reason)
        case .success(let moved):
            let persistError = moves.add(HelperMoveRecord(uid: requester.uid, trashed: moved.trashed,
                                                          original: plan.location, device: moved.device,
                                                          inode: moved.inode, date: Date(),
                                                          volumeUUID: moved.volumeUUID))
            return HelperReply(status: .ok, message: done, trashedPath: moved.trashed, originalPath: plan.location,
                               bytes: bytes, warning: persistError)
        }
    }

    func restore(_ plan: HelperRestorePlan, requester: HelperRequester) -> HelperReply {
        guard let record = moves.find(uid: requester.uid, trashed: plan.trashed, original: plan.destination) else {
            return .refused("HouseKeeper's helper didn't move this item there, so it won't put it back.")
        }
        switch HelperTrashMover.restore(plan, record: record, requester: requester) {
        case .failure(let failure):
            return .failed(failure.reason)
        case .success:
            moves.remove(record)
            return HelperReply(status: .ok, message: "Put back.", originalPath: plan.destination)
        }
    }
}

/// What the helper reports about itself in reply to `status`.
public struct HelperAbout: Sendable, Equatable {
    /// `CFBundleVersion` of the app bundle the helper runs from.
    public let build: String?
    public let appPath: String?

    public init(build: String? = nil, appPath: String? = nil) {
        self.build = build
        self.appPath = appPath
    }
}

/// Decodes, validates, executes and logs one request. Every request is logged with its operation name and outcome.
public struct HelperService: Sendable {
    public let validator: HelperValidator
    public let executor: any HelperExecuting
    public let about: HelperAbout

    public init(validator: HelperValidator, executor: any HelperExecuting, about: HelperAbout = HelperAbout()) {
        self.validator = validator
        self.executor = executor
        self.about = about
    }

    /// `requester` is nil on a status-only connection (not the user at the console).
    public func handle(_ data: Data, from requester: HelperRequester?) async -> Data {
        HelperWire.encode(await reply(to: data, from: requester))
    }

    func reply(to data: Data, from requester: HelperRequester?) async -> HelperReply {
        guard let request = HelperWire.decodeRequest(data) else {
            helperLog.error("refused an unreadable request from uid \(requester?.uid ?? 0)")
            return .refused("The helper couldn't read that request.")
        }
        // Before the version check, so an app of another version learns why it can't use this helper.
        if case .status = request.operation { return status(for: requester) }
        guard let requester else {
            helperLog.notice("refused \(request.operation.name, privacy: .public) on a status-only connection")
            return .refused(Self.consoleOnly)
        }
        guard request.version == HelperConstants.protocolVersion else {
            return .refused("This copy of HouseKeeper doesn't match its helper. Reinstall the helper in Settings.")
        }
        let name = request.operation.name
        switch validator.validate(request.operation, for: requester) {
        case .failure(let refusal):
            helperLog.notice("refused \(name, privacy: .public) for uid \(requester.uid): \(refusal.reason, privacy: .public)")
            return .refused(refusal.reason)
        case .success(let operation):
            let reply = await executor.execute(operation, for: requester)
            helperLog.notice("\(name, privacy: .public) for uid \(requester.uid): \(reply.status.rawValue, privacy: .public) \(reply.message, privacy: .public)")
            return reply
        }
    }

    static let consoleOnly = "HouseKeeper's helper only takes requests from the person using this Mac at its screen."

    /// No side effects: who the helper is and whether it takes this connection's requests.
    func status(for requester: HelperRequester?) -> HelperReply {
        let info = HelperStatusInfo(protocolVersion: HelperConstants.protocolVersion, build: about.build,
                                    appPath: about.appPath, accepted: requester != nil, uid: requester?.uid,
                                    note: requester == nil ? Self.consoleOnly : nil)
        helperLog.debug("status for uid \(requester?.uid ?? 0): accepted \(info.accepted)")
        return HelperReply(status: .ok, message: requester == nil ? Self.consoleOnly : "Ready.", info: info)
    }
}
