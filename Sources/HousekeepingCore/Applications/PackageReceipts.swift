import Foundation

/// Installer package receipts, read through the command runner with `pkgutil` (read-only).
/// Forgetting a receipt needs administrator rights and runs only on the user's click.
public actor PackageReceipts {
    public static let pkgutil = "/usr/sbin/pkgutil"
    private let runner: any CommandRunning
    private var cachedIDs: [String]?

    public init(runner: any CommandRunning) { self.runner = runner }

    /// `pkgutil --pkgs`, cached for the session. Empty when it can't be read.
    public func allPackageIDs() async -> [String] {
        if let cachedIDs { return cachedIDs }
        let ids: [String]
        do {
            let result = try await runner.run(Self.pkgutil, ["--pkgs"])
            ids = result.succeeded ? Self.lines(result.stdout) : []
            if !result.succeeded { coreLog.error("pkgutil --pkgs failed: \(result.stderr, privacy: .public)") }
        } catch {
            coreLog.error("pkgutil --pkgs: \(error.description, privacy: .public)")
            ids = []
        }
        cachedIDs = ids
        return ids
    }

    /// Package IDs that installed `path` (`pkgutil --file-info`).
    public func installers(of path: String) async -> [String] {
        guard let result = try? await runner.run(Self.pkgutil, ["--file-info", path]), result.succeeded else { return [] }
        return Self.parseFileInfo(result.stdout)
    }

    /// Number of paths the receipt lists (`pkgutil --files`), or nil if it can't be read.
    public func fileCount(_ packageID: String) async -> Int? {
        guard Self.isValidPackageID(packageID),
              let result = try? await runner.run(Self.pkgutil, ["--files", packageID]), result.succeeded else { return nil }
        return Self.lines(result.stdout).count
    }

    /// Receipts that belong to `bundleID`, or that installed the app at `appPath`. Apple's own
    /// receipts (the system installs most of /Applications' Apple apps) are never included.
    public func receipts(bundleID: String?, appPath: String) async -> [String] {
        var matches: [String] = []
        if let bundleID {
            matches = await allPackageIDs().filter { ComponentMatcher.belongs($0, to: bundleID) }
        }
        for id in await installers(of: appPath) where !matches.contains(id) { matches.append(id) }
        return matches.filter { !ComponentMatcher.isAppleNamespace($0) && Self.isValidPackageID($0) }
    }

    /// The admin command that forgets receipts: one `osascript … with administrator privileges`
    /// prompt for all of them, stopping at the first failure. Nil if any ID has unexpected characters.
    /// Defence in depth: the allowlist refuses odd IDs first, then the shared builder quotes every word anyway.
    public static func forgetCommand(_ packageIDs: [String]) -> (executable: String, arguments: [String])? {
        guard !packageIDs.isEmpty, packageIDs.allSatisfy(isValidPackageID) else { return nil }
        let commands = packageIDs.map { SystemCommand(pkgutil, ["--forget", $0]) }
        guard let command = AdministratorScript.command(commands, chain: .allOrNothing) else { return nil }
        return (command.executable, command.arguments)
    }

    /// Runs `forgetCommand`. Call only from an explicit user click (it changes the system).
    /// M8: with the helper on, each receipt is forgotten through it instead of the password prompt.
    public static func forget(_ packageIDs: [String], runner: any CommandRunning,
                              helper: HelperRoute? = nil) async -> Result<Void, CommandError> {
        guard let command = forgetCommand(packageIDs) else {
            return .failure(.launchFailed("Unexpected characters in a package ID; nothing was changed."))
        }
        if let route = helper?.current {
            let step = SystemStep.admin(packageIDs.map(HelperCommands.forget))
            guard let operations = HelperOperation.operations(for: step) else {
                return .failure(.launchFailed("Unexpected package IDs; nothing was changed."))
            }
            if case .failed(let message) = await HelperSteps.perform(operations, via: route) {
                return .failure(.failed(CommandResult(status: 1, stdout: "", stderr: message)))
            }
            return .success(())
        }
        do {
            let result = try await runner.run(command.executable, command.arguments)
            return result.succeeded ? .success(()) : .failure(.failed(result))
        } catch {
            return .failure(error)
        }
    }

    /// Reverse-DNS style IDs only, so an ID can never inject shell or AppleScript syntax.
    public static func isValidPackageID(_ id: String) -> Bool {
        guard let first = id.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        return id.count <= 200 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
    }

    static func parseFileInfo(_ output: String) -> [String] {
        lines(output).compactMap { line in
            line.hasPrefix("pkgid: ") ? String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) : nil
        }
    }

    static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
