import Darwin
import Foundation
import SystemConfiguration

/// Identifies who is asking: the connection's effective user (which XPC takes from the peer's audit token), only when
/// that user is the one logged in at the console, with their real home folder.
public enum ConsoleRequester {
    public static func resolve(_ connection: NSXPCConnection) -> HelperRequester? {
        let uid = connection.effectiveUserIdentifier
        guard uid != 0, consoleUID() == uid, let home = homeDirectory(of: uid), let real = PathUtils.realPath(home) else {
            return nil
        }
        return HelperRequester(uid: uid, home: URL(fileURLWithPath: real, isDirectory: true))
    }

    static func consoleUID() -> uid_t? {
        var uid: uid_t = 0
        guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil else { return nil }
        return uid
    }

    static func homeDirectory(of uid: uid_t) -> String? {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 4096)
        guard getpwuid_r(uid, &entry, &buffer, buffer.count, &result) == 0, result != nil, let dir = entry.pw_dir else {
            return nil
        }
        return String(cString: dir)
    }
}

/// The helper process (`Sources/HousekeepingHelper/main.swift` calls `run()`). Started on demand by launchd as root
/// after the user installed it from Settings; it refuses to start any other way, and quits when idle.
public enum HelperDaemon {
    public static func run() -> Never {
        guard geteuid() == 0, getppid() == 1 else {
            helperLog.error("refusing to start: Housekeeper's helper only runs when launchd starts it as root")
            exit(EX_NOPERM)
        }
        let executable = URL(fileURLWithPath: executablePath())
        // Its names come from the app it ships in (HelperIdentity), so each flavour listens on its own service.
        guard let app = HelperCodeRequirement.enclosingApp(of: executable), let identity = HelperIdentity.of(appBundle: app) else {
            helperLog.error("refusing to start: not inside a Housekeeper app bundle with a known bundle ID")
            exit(EX_CONFIG)
        }
        guard let requirement = HelperCodeRequirement.clientRequirement(helperExecutable: executable, identity: identity) else {
            helperLog.error("refusing to start: no valid code-signing requirement for the app could be built")
            exit(EX_CONFIG)
        }
        let service = HelperService(
            validator: HelperValidator(roots: .system, appBundle: app, appBundleID: identity.appBundleID),
            executor: HelperExecutor(runner: ProcessCommandRunner(), moves: HelperMoveStore(fileURL: HelperMoveStore.defaultURL)),
            about: HelperAbout(build: HelperAppInfo.read(app)?.build, appPath: app.path))
        let activity = HelperActivity { exit(0) }
        let delegate = HelperListenerDelegate(service: service, activity: activity, requester: ConsoleRequester.resolve)
        let listener = NSXPCListener(machServiceName: identity.machServiceName)
        listener.setConnectionCodeSigningRequirement(requirement)
        listener.delegate = delegate
        listener.resume()
        activity.start()
        helperLog.notice("helper \(identity.label, privacy: .public) started; clients must satisfy: \(requirement, privacy: .public)")
        withExtendedLifetime((listener, delegate)) { dispatchMain() }
    }

    static func executablePath() -> String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return CommandLine.arguments[0] }
        let path = HelperTrashMover.string(buffer)
        return PathUtils.realPath(path) ?? path
    }
}
