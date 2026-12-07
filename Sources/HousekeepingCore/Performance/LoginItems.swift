import Darwin
import Foundation

/// A login item or app-managed background item, as macOS's background-task records describe it.
public struct LoginItem: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable { case loginItem, appBackgroundItem }
    public let id: String
    public let name: String
    public let kind: Kind
    public let developer: String?
    public let teamID: String?
    public let bundleID: String?
    public let url: String?
    public let executablePath: String?
    /// Turned on by its app.
    public let isEnabled: Bool
    /// Allowed by the user in System Settings.
    public let isAllowed: Bool

    public var isOn: Bool { isEnabled && isAllowed }
}

public enum LoginItemsResult: Sendable {
    case loaded([LoginItem])
    case unavailable(String)
}

/// Login items are read-only in v1: macOS keeps them in a root-owned database, and the only
/// read path without a helper is `sfltool dumpbtm`, which asks for an administrator password.
/// So it runs only when the user clicks "Show Login Items". Changes happen in System Settings.
public enum LoginItemsReader {
    public static let limits = """
        macOS keeps login items in a protected list. HouseKeeper reads it with the system's sfltool, \
        which asks for your administrator password and only reads. HouseKeeper can't switch these on \
        or off: macOS allows that only in System Settings › General › Login Items & Extensions. \
        Apple's own items aren't shown.
        """

    public static func read(runner: any CommandRunning, uid: uid_t = getuid()) async -> LoginItemsResult {
        do {
            let result = try await runner.run("/usr/bin/sfltool", ["dumpbtm"])
            guard result.succeeded else {
                let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                return .unavailable(message.isEmpty ? "macOS didn't share its login item records." : message)
            }
            return .loaded(parse(result.stdout, uid: uid))
        } catch {
            return .unavailable(error.description)
        }
    }

    /// Parses `sfltool dumpbtm`: sections per UID, numbered records of `Key: Value` lines.
    public static func parse(_ text: String, uid: uid_t) -> [LoginItem] {
        var items: [LoginItem] = []
        var currentUID: Int?
        var record: [String: String] = [:]

        func flush() {
            defer { record = [:] }
            guard currentUID == Int(uid), let item = makeItem(record) else { return }
            items.append(item)
        }

        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Records for UID") {
                flush()
                let number = line.dropFirst("Records for UID".count).trimmingCharacters(in: .whitespaces)
                    .split(separator: " ").first.flatMap { Int($0) }
                currentUID = number
                continue
            }
            if line.hasPrefix("#"), line.hasSuffix(":"), Int(line.dropFirst().dropLast()) != nil {
                flush()
                continue
            }
            guard let colon = line.range(of: ": ") else { continue }
            let key = String(line[..<colon.lowerBound])
            record[key] = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        flush()
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func makeItem(_ record: [String: String]) -> LoginItem? {
        guard let type = record["Type"], let uuid = record["UUID"] else { return nil }
        let kind: LoginItem.Kind
        if type.contains("login item") {
            kind = .loginItem
        } else if type.hasPrefix("agent ") || type.hasPrefix("daemon ") {
            kind = .appBackgroundItem // registered by an app (not a plist in the launchd folders)
        } else {
            return nil
        }
        let bundleID = record["Bundle Identifier"].flatMap(clean)
        let identifier = record["Identifier"].flatMap(clean)
        let isApple = [bundleID, identifier, record["Parent Identifier"].flatMap(clean)]
            .compactMap { $0 }.contains { stripTypePrefix($0).lowercased().hasPrefix("com.apple.") }
        if isApple { return nil }
        let disposition = record["Disposition"] ?? ""
        let flags = disposition.drop(while: { $0 != "[" }).dropFirst().prefix(while: { $0 != "]" })
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let name = record["Name"].flatMap(clean)
            ?? bundleID ?? identifier.map(stripTypePrefix) ?? "Unnamed item"
        return LoginItem(id: uuid, name: name, kind: kind, developer: record["Developer Name"].flatMap(clean),
                         teamID: record["Team Identifier"].flatMap(clean), bundleID: bundleID,
                         url: record["URL"].flatMap(clean), executablePath: record["Executable Path"].flatMap(clean),
                         isEnabled: flags.contains("enabled"), isAllowed: flags.contains("allowed"))
    }

    private static func clean(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || trimmed == "(null)" ? nil : trimmed
    }

    /// BTM identifiers may carry a numeric type prefix: `4.com.vendor.helper`.
    static func stripTypePrefix(_ identifier: String) -> String {
        guard let dot = identifier.firstIndex(of: "."), Int(identifier[..<dot]) != nil else { return identifier }
        return String(identifier[identifier.index(after: dot)...])
    }
}
