import Darwin
import Foundation

/// An outdated Homebrew cask, from `brew outdated --cask --json=v2` (read-only).
public struct HomebrewCask: Sendable, Equatable {
    public let token: String
    public let installedVersion: String?
    public let currentVersion: String

    public init(token: String, installedVersion: String?, currentVersion: String) {
        self.token = token
        self.installedVersion = installedVersion
        self.currentVersion = currentVersion
    }

    /// The cask's public page (link out only; Housekeeper never runs `brew upgrade`).
    public var pageURL: URL? {
        token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            .flatMap { URL(string: "https://formulae.brew.sh/cask/\($0)") }
    }
}

public enum Homebrew {
    static let locations = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// `brew` if it's installed (re-based under HK_ROOT, so fixtures can provide a stand-in).
    public static func executable(_ roots: Roots) -> URL? {
        locations.map { roots.path($0) }.first { access($0.path, X_OK) == 0 }
    }

    /// Runs `brew outdated --cask --json=v2` with auto-update turned off, so nothing changes.
    public static func outdatedCasks(brew: URL, runner: any CommandRunning) async -> Result<[HomebrewCask], UpdateFailure> {
        let result: CommandResult
        do {
            result = try await runner.run("/usr/bin/env", ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1",
                                                          brew.path, "outdated", "--cask", "--json=v2"])
        } catch {
            return .failure(UpdateFailure(name: "Homebrew", reason: error.description))
        }
        guard result.succeeded else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(UpdateFailure(name: "Homebrew", reason: message.isEmpty ? "brew exited with status \(result.status)" : message))
        }
        do {
            return .success(try parseOutdated(Data(result.stdout.utf8)))
        } catch {
            coreLog.error("brew outdated JSON: \(error.localizedDescription, privacy: .public)")
            return .failure(UpdateFailure(name: "Homebrew", reason: "brew's answer couldn't be read."))
        }
    }

    struct Outdated: Decodable {
        struct Cask: Decodable {
            let name: String
            let installedVersions: [String]
            let currentVersion: String

            enum CodingKeys: String, CodingKey {
                case name, installedVersions = "installed_versions", currentVersion = "current_version"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                name = try container.decode(String.self, forKey: .name)
                currentVersion = try container.decode(String.self, forKey: .currentVersion)
                // Older brew versions wrote a single string here.
                if let list = try? container.decode([String].self, forKey: .installedVersions) {
                    installedVersions = list
                } else {
                    installedVersions = (try? container.decode(String.self, forKey: .installedVersions)).map { [$0] } ?? []
                }
            }
        }
        let casks: [Cask]
    }

    public static func parseOutdated(_ data: Data) throws -> [HomebrewCask] {
        try JSONDecoder().decode(Outdated.self, from: data).casks.map {
            HomebrewCask(token: $0.name, installedVersion: $0.installedVersions.last, currentVersion: $0.currentVersion)
        }
    }

    /// Casks are named after the app: `google-chrome` ↔ "Google Chrome", `firefox@beta` ↔ "Firefox".
    public static func cask(for app: AppRecord, in casks: [HomebrewCask]) -> HomebrewCask? {
        let names = Set(app.matchNames.map(normalized))
        return casks.first { names.contains(normalized(String($0.token.split(separator: "@").first ?? ""))) }
    }

    static func normalized(_ name: String) -> String {
        String(name.lowercased().filter { $0.isLetter || $0.isNumber })
    }
}
