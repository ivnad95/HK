import Foundation

/// Where the helper lives inside Housekeeper.app, and what its launchd plist must say. The app uses this to tell
/// "not in this build" apart from "not installed"; tests check the shipped plist and a bundle against it. The plist's
/// names come from `HelperIdentity` (the app's flavour).
public enum HelperBundleLayout {
    public static func helperBinary(in app: URL) -> URL { app.appendingPathComponent(HelperConstants.bundleProgram) }
    public static func plist(in app: URL, identity: HelperIdentity = .current) -> URL {
        app.appendingPathComponent(HelperConstants.plistFolder).appendingPathComponent(identity.plistName)
    }

    /// Empty when the bundle carries a helper binary and a correct plist; otherwise what's wrong, in plain words.
    public static func problems(in app: URL, identity: HelperIdentity = .current) -> [String] {
        var problems: [String] = []
        if !FileManager.default.isExecutableFile(atPath: helperBinary(in: app).path) {
            problems.append("The helper program isn't in this copy of HouseKeeper.")
        }
        guard let data = try? Data(contentsOf: plist(in: app, identity: identity)) else {
            return problems + ["The helper's launchd file isn't in this copy of HouseKeeper."]
        }
        return problems + plistProblems(data, identity: identity)
    }

    /// On demand only (no RunAtLoad/KeepAlive), started from the bundle, reachable by its Mach service, shown under
    /// Housekeeper in System Settings › Login Items.
    public static func plistProblems(_ data: Data, identity: HelperIdentity = .current) -> [String] {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return ["The helper's launchd file can't be read."]
        }
        let label = identity.label
        var problems: [String] = []
        if plist["Label"] as? String != label { problems.append("Label must be \(label).") }
        if plist["BundleProgram"] as? String != HelperConstants.bundleProgram { problems.append("BundleProgram must be \(HelperConstants.bundleProgram).") }
        if plist["Program"] != nil || plist["ProgramArguments"] != nil { problems.append("Program paths must not be set; BundleProgram is used.") }
        let services = plist["MachServices"] as? [String: Any]
        if services?.count != 1 || services?[identity.machServiceName] as? Bool != true {
            problems.append("MachServices must list only \(identity.machServiceName).")
        }
        if plist["AssociatedBundleIdentifiers"] as? [String] != [identity.appBundleID] {
            problems.append("AssociatedBundleIdentifiers must be [\(identity.appBundleID)].")
        }
        for key in ["RunAtLoad", "KeepAlive"] where plist[key] != nil { problems.append("\(key) must not be set (on demand only).") }
        return problems
    }
}
