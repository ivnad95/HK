import Darwin
import Foundation

public enum LaunchItemAction: String, Sendable, CaseIterable {
    /// Stop now and keep it from starting again; the file stays and can be enabled again.
    case disable
    case enable
    /// Stop now and move the plist to the Trash (Undo puts it back).
    case remove
}

public struct LaunchActionOutcome: Sendable {
    public var steps: [StepOutcome] = []
    public var trash: TrashOutcome?
    public var succeeded = false
    public var message = ""
}

/// Disable / enable / remove a launch item. Every step needs a `UserConfirmation`; daemons go
/// through one administrator prompt. The plist itself only ever moves via `TrashService`.
public struct LaunchItemActions: Sendable {
    public let changer: SystemChanger
    public let trash: TrashService
    public let uid: uid_t

    public init(changer: SystemChanger, trash: TrashService, uid: uid_t = getuid()) {
        self.changer = changer
        self.trash = trash
        self.uid = uid
    }

    static let launchctl = "/bin/launchctl"

    public static func serviceTarget(_ item: LaunchItem, uid: uid_t) -> String {
        item.kind == .daemon ? "system/\(item.label)" : "gui/\(uid)/\(item.label)"
    }

    /// Whether an action is offered at all for this item.
    public static func isAvailable(_ action: LaunchItemAction, for item: LaunchItem) -> Bool {
        switch action {
        case .disable: !item.isDisabled && item.problem == nil
        case .enable: item.isDisabled && item.problem == nil
        case .remove: item.canRemove
        }
    }

    /// The exact steps, in order. A failed `bootout` (job not loaded) doesn't stop what follows.
    public static func steps(_ action: LaunchItemAction, for item: LaunchItem, uid: uid_t) -> [SystemStep] {
        let target = serviceTarget(item, uid: uid)
        let bootout = SystemCommand(launchctl, ["bootout", target])
        switch (action, item.kind) {
        case (.disable, .daemon):
            return [.admin([bootout, SystemCommand(launchctl, ["disable", target])])]
        case (.disable, _):
            return [.user(bootout), .user(SystemCommand(launchctl, ["disable", target]))]
        case (.enable, .daemon):
            return [.admin([SystemCommand(launchctl, ["enable", target])])]
        case (.enable, _):
            return [.user(SystemCommand(launchctl, ["enable", target]))]
        case (.remove, _):
            return item.isLoaded ? [.user(bootout)] : []
        }
    }

    public func perform(_ action: LaunchItemAction, on item: LaunchItem, confirmed: UserConfirmation) async -> LaunchActionOutcome {
        var outcome = LaunchActionOutcome()
        guard Self.isAvailable(action, for: item) else {
            outcome.message = action == .remove
                ? "Removing a system-wide item needs administrator rights. Disable it instead."
                : "Not available for this item."
            return outcome
        }
        let steps = Self.steps(action, for: item, uid: uid)
        for step in steps {
            let result = await changer.perform(step, confirmed: confirmed)
            outcome.steps.append(result)
            let isBootout = step.commands.first?.arguments.first == "bootout" && step.commands.count == 1
            if !result.isSuccess && !isBootout {
                outcome.message = result.message
                return outcome
            }
        }
        if action == .remove {
            let moved = trash.moveToTrash([TrashRequest(url: item.plistURL, allowedRoot: item.allowedRoot)], module: .performance)
            outcome.trash = moved
            outcome.succeeded = !moved.moved.isEmpty
            outcome.message = moved.failures.first?.reason ?? "Moved \(item.ownerName.map { "\($0)'s background item" } ?? "the background item") to the \(TrashWording.name)."
            return outcome
        }
        outcome.succeeded = true
        outcome.message = action == .disable ? "Stopped and won't start again." : "Enabled. It starts at the next login or restart."
#if HOUSEKEEPER_DEV
        if outcome.steps.contains(where: { if case .simulated = $0 { true } else { false } }) {
            outcome.message = "Simulated (development root): nothing was changed."
        }
#endif
        return outcome
    }
}
