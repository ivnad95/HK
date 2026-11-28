import Foundation

/// M21: what a real-Mac audit found that Cleanup missed. Project dependency folders that a lockfile can rebuild,
/// leftover temporary folders of developer tools, and XcodeBuildMCP's per-project build data.
extension CleanupSources {
    static let leftoverStale: TimeInterval = 3_600
    /// Folders looked at while finding projects, so a huge home folder can't make the scan crawl.
    static let projectSearchLimit = 4_000
    static let projectSearchDepth = 3

    /// One dependency or build-cache folder kind: its name, what must sit beside it, and what must be inside it.
    struct DependencyKind {
        let folder: String
        let title: String
        /// Groups of file names; every group needs one of its names in the project (a lockfile, a manifest, a tool's
        /// config), so the folder can be rebuilt exactly. "*.py" means any name with that suffix.
        let needs: [Set<String>]
        /// Any one of these inside the folder (same "*.ext" form): proof it is what its name says.
        let marker: Set<String>
        /// Generic names (build, vendor, bin, Binaries) hold people's own files too often: review even with the marker.
        var risk: Risk = .safe
        /// Ticked only when the file inside equals the one beside, byte for byte (CocoaPods' own "up to date" test).
        var sameAs: (inside: String, beside: String)? = nil
        var detail: String? = nil
        var rebuildHint: String = "Rebuilds on next tool run"
    }

    static let nodeLocks: Set<String> = ["package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml",
                                         "bun.lockb", "bun.lock"]
    static let pythonManifests: Set<String> = ["pyproject.toml", "requirements.txt", "uv.lock", "poetry.lock",
                                               "Pipfile.lock", "setup.py"]
    static let pythonSources: Set<String> = ["*.py", "pyproject.toml", "setup.cfg", "tox.ini", "pytest.ini"]
    static let gradleFiles: Set<String> = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    static let dotnetProjects: Set<String> = ["*.csproj", "*.fsproj", "*.vbproj"]

    /// M24b: the rows after the first four follow kondo's marker table and npkill's "never list dist, coverage, out,
    /// public" warnings (both MIT; `docs/research/M24/clutter-dev.md` §5.1); the inside markers are each tool's own
    /// on-disk layout. Saved, Build(s), zig-out and MemoryCaptures are deliberately absent: they hold work.
    static let dependencyKinds: [DependencyKind] = [
        DependencyKind(folder: "node_modules", title: "Node packages", needs: [nodeLocks],
                       marker: [".package-lock.json", ".modules.yaml", ".yarn-integrity", ".yarn-state.yml", ".bin"],
                       rebuildHint: "Rebuilds with npm/pnpm/yarn/bun install"),
        DependencyKind(folder: ".venv", title: "Python environment", needs: [pythonManifests], marker: ["pyvenv.cfg"],
                       rebuildHint: "Rebuilds with pip/uv/poetry"),
        DependencyKind(folder: "venv", title: "Python environment", needs: [pythonManifests], marker: ["pyvenv.cfg"],
                       rebuildHint: "Rebuilds with pip/uv/poetry"),
        DependencyKind(folder: "target", title: "Rust build", needs: [["Cargo.toml"]], marker: ["CACHEDIR.TAG"],
                       rebuildHint: "Rebuilds with cargo build"),
        // Apple
        DependencyKind(folder: ".build", title: "Swift package build", needs: [["Package.swift", "Package.resolved"]],
                       marker: ["workspace-state.json"], rebuildHint: "Rebuilds with swift build"),
        DependencyKind(folder: "Pods", title: "CocoaPods", needs: [["Podfile.lock"]], marker: ["Manifest.lock"],
                       sameAs: (inside: "Manifest.lock", beside: "Podfile.lock"), rebuildHint: "Rebuilds with pod install"),
        // Dart, Flutter, Android
        DependencyKind(folder: ".dart_tool", title: "Dart tool cache", needs: [["pubspec.lock"]], marker: ["package_config.json"],
                       rebuildHint: "Rebuilds with dart/flutter pub get"),
        DependencyKind(folder: "build", title: "Flutter build", needs: [["pubspec.lock"]], marker: [".last_build_id"], risk: .review,
                       rebuildHint: "Rebuilds with flutter build"),
        DependencyKind(folder: ".gradle", title: "Gradle cache", needs: [gradleFiles], marker: ["buildOutputCleanup"],
                       rebuildHint: "Rebuilds with gradle"),
        DependencyKind(folder: "build", title: "Gradle build", needs: [gradleFiles, [".gradle"]],
                       marker: ["intermediates", "generated"], risk: .review, rebuildHint: "Rebuilds with gradle build"),
        DependencyKind(folder: ".cxx", title: "Android native build", needs: [gradleFiles], marker: ["Debug", "Release"],
                       rebuildHint: "Rebuilds with gradle build"),
        // Elixir, PHP, Go, Terraform, Haskell
        DependencyKind(folder: "_build", title: "Elixir build", needs: [["mix.lock"]], marker: ["dev", "test"],
                       rebuildHint: "Rebuilds with mix compile"),
        DependencyKind(folder: "vendor", title: "Composer packages", needs: [["composer.lock"]], marker: ["autoload.php"], risk: .review,
                       rebuildHint: "Rebuilds with composer install"),
        DependencyKind(folder: "vendor", title: "Go modules", needs: [["go.sum"]], marker: ["modules.txt"], risk: .review,
                       rebuildHint: "Rebuilds with go mod vendor"),
        DependencyKind(folder: ".terraform", title: "Terraform providers", needs: [[".terraform.lock.hcl"]],
                       marker: ["providers"], risk: .review, rebuildHint: "Rebuilds with terraform init"),
        DependencyKind(folder: ".stack-work", title: "Haskell Stack build", needs: [["stack.yaml"]], marker: ["install", "dist"],
                       rebuildHint: "Rebuilds with stack build"),
        DependencyKind(folder: "dist-newstyle", title: "Cabal build", needs: [["cabal.project", "*.cabal"]], marker: ["cache"],
                       rebuildHint: "Rebuilds with cabal build"),
        // Python tool caches: any .py file beside them is enough.
        DependencyKind(folder: "__pycache__", title: "Python bytecode", needs: [pythonSources], marker: ["*.pyc"]),
        DependencyKind(folder: ".pytest_cache", title: "pytest cache", needs: [pythonSources], marker: ["CACHEDIR.TAG"]),
        DependencyKind(folder: ".mypy_cache", title: "mypy cache", needs: [pythonSources], marker: ["CACHEDIR.TAG"]),
        DependencyKind(folder: ".ruff_cache", title: "Ruff cache", needs: [pythonSources], marker: ["CACHEDIR.TAG"]),
        DependencyKind(folder: ".tox", title: "tox environments", needs: [["tox.ini", "pyproject.toml", "setup.cfg"]],
                       marker: ["CACHEDIR.TAG", ".tox-config1"], rebuildHint: "Rebuilds with tox"),
        DependencyKind(folder: "htmlcov", title: "Coverage report", needs: [pythonSources], marker: ["index.html", "status.json"],
                       risk: .review),
        DependencyKind(folder: ".ipynb_checkpoints", title: "Notebook checkpoints", needs: [["*.ipynb"]],
                       marker: ["*-checkpoint.ipynb"], risk: .review),
        // Node build caches: a lockfile and the framework's config.
        DependencyKind(folder: ".next", title: "Next.js build",
                       needs: [nodeLocks, ["next.config.js", "next.config.mjs", "next.config.ts", "next.config.cjs"]],
                       marker: ["BUILD_ID", "cache"]),
        DependencyKind(folder: ".nuxt", title: "Nuxt build", needs: [nodeLocks, ["nuxt.config.js", "nuxt.config.ts", "nuxt.config.mjs"]],
                       marker: ["nuxt.d.ts", "tsconfig.json"]),
        DependencyKind(folder: ".turbo", title: "Turborepo cache", needs: [nodeLocks, ["turbo.json"]], marker: ["cache", "daemon"]),
        DependencyKind(folder: ".parcel-cache", title: "Parcel cache", needs: [nodeLocks], marker: ["data.mdb", "*.txt"]),
        DependencyKind(folder: ".angular", title: "Angular cache", needs: [nodeLocks, ["angular.json"]], marker: ["cache"]),
        DependencyKind(folder: ".svelte-kit", title: "SvelteKit build",
                       needs: [nodeLocks, ["svelte.config.js", "svelte.config.ts", "svelte.config.mjs"]],
                       marker: ["ambient.d.ts", "tsconfig.json", "generated", "output"]),
        DependencyKind(folder: ".astro", title: "Astro cache", needs: [nodeLocks, ["astro.config.mjs", "astro.config.js", "astro.config.ts"]],
                       marker: ["types.d.ts", "content.d.ts", "data-store.json"]),
        DependencyKind(folder: ".expo", title: "Expo cache", needs: [nodeLocks, ["app.json", "app.config.js", "app.config.ts"]],
                       marker: ["devices.json", "web", "README.md"]),
        DependencyKind(folder: ".nx", title: "Nx cache", needs: [nodeLocks, ["nx.json"]], marker: ["cache", "workspace-data"]),
        DependencyKind(folder: ".docusaurus", title: "Docusaurus build",
                       needs: [nodeLocks, ["docusaurus.config.js", "docusaurus.config.ts", "docusaurus.config.mjs"]],
                       marker: ["routes.js", "site-metadata.json", "globalData.json"]),
        DependencyKind(folder: "storybook-static", title: "Storybook build", needs: [nodeLocks, [".storybook"]],
                       marker: ["iframe.html", "project.json"]),
        DependencyKind(folder: ".vite", title: "Vite cache",
                       needs: [nodeLocks, ["vite.config.js", "vite.config.ts", "vite.config.mjs", "vitest.config.ts", "vitest.config.js"]],
                       marker: ["deps", "vitest", "results.json"]),
        // .NET, CMake, Zig, game engines
        DependencyKind(folder: "obj", title: ".NET build", needs: [dotnetProjects], marker: ["project.assets.json"],
                       rebuildHint: "Rebuilds with dotnet build"),
        DependencyKind(folder: "bin", title: ".NET output", needs: [dotnetProjects], marker: ["Debug", "Release"], risk: .review,
                       rebuildHint: "Rebuilds with dotnet build"),
        DependencyKind(folder: "build", title: "CMake build", needs: [["CMakeLists.txt"]], marker: ["CMakeCache.txt"], risk: .review,
                       rebuildHint: "Rebuilds with cmake --build"),
        DependencyKind(folder: "cmake-build-debug", title: "CMake build", needs: [["CMakeLists.txt"]], marker: ["CMakeCache.txt"],
                       rebuildHint: "Rebuilds with cmake --build"),
        DependencyKind(folder: "cmake-build-release", title: "CMake build", needs: [["CMakeLists.txt"]], marker: ["CMakeCache.txt"],
                       rebuildHint: "Rebuilds with cmake --build"),
        DependencyKind(folder: "zig-cache", title: "Zig cache", needs: [["build.zig"]], marker: ["h", "o", "z"],
                       rebuildHint: "Rebuilds with zig build"),
        DependencyKind(folder: ".zig-cache", title: "Zig cache", needs: [["build.zig"]], marker: ["h", "o", "z"],
                       rebuildHint: "Rebuilds with zig build"),
        DependencyKind(folder: ".godot", title: "Godot cache", needs: [["project.godot"]], marker: ["imported", "editor"]),
        DependencyKind(folder: "Library", title: "Unity Library", needs: [["ProjectSettings"], ["Assets"]],
                       marker: ["ArtifactDB", "PackageCache"],
                       detail: "Unity imports every asset again when the project next opens, which can take a while"),
        DependencyKind(folder: "Intermediate", title: "Unreal intermediate files", needs: [["*.uproject"]],
                       marker: ["Build", "ProjectFiles"]),
        DependencyKind(folder: "DerivedDataCache", title: "Unreal derived data", needs: [["*.uproject"]], marker: ["Boot.ddc"]),
        DependencyKind(folder: "Binaries", title: "Unreal binaries", needs: [["*.uproject"]], marker: ["Mac", "Win64", "Linux"],
                       risk: .review),
    ]

    /// Home folders never searched for projects; Desktop, Documents and Downloads only with Full Disk Access (macOS asks
    /// about each of them otherwise).
    static let projectSkip: Set<String> = ["Library", "Applications", "Movies", "Music", "Pictures", "Public"]
    static let protectedHomeFolders: Set<String> = ["Desktop", "Documents", "Downloads"]

    /// Dependency folders of projects in the home folder, or in the folders chosen in Settings › Scanning (up to 3 levels
    /// down). Ticked only when ticking is on, the project has a lockfile or manifest to rebuild them from, and neither
    /// the project nor the folder changed for `dependencyDays` (60 unless changed).
    // ponytail: no git check (ignored, clean); a folder whose files git tracks still comes back from the Trash.
    static func projectDependencies(_ ctx: CleanupContext) -> CategoryResult {
        let info = CleanupCatalog.projectDependencies
        let settings = ctx.options.settings
        // The home folder's system and media folders are never entered on the way down (a folder chosen inside one
        // is searched). Without Full Disk Access nothing in Desktop, Documents or Downloads is read, chosen or not.
        let skipped = Set(projectSkip.map { ctx.roots.home($0).path })
        let protected = ctx.options.fullDiskAccess ? [] : protectedHomeFolders.map { ctx.roots.home($0).path }
        func isOffLimits(_ path: String) -> Bool {
            skipped.contains(path) || protected.contains { PathUtils.isInside(path, $0, caseInsensitive: true) }
        }
        func searchable(_ entry: ListedEntry) -> Bool {
            entry.isDirectory && !entry.isSymlink && !entry.name.hasPrefix(".") && entry.name != "node_modules"
                && !FileTypes.isPackage(directoryName: entry.name) && !isOffLimits(entry.url.path)
        }
        let home = PathUtils.normalize(ctx.roots.home.path)
        var queue: [(url: URL, depth: Int)] = []
        var deniedCount = 0
        for start in (settings.projectFolders.isEmpty ? [home] : settings.projectFolders.map(PathUtils.normalize))
        where !isOffLimits(start) {
            if start.caseInsensitiveCompare(home) == .orderedSame {
                // The home folder itself is never a project: the search starts with its folders.
                switch ctx.list(ctx.roots.home) {
                case .listed(let top):
                    queue += top.filter(searchable).map { (url: $0.url, depth: 1) }
                case .denied:
                    deniedCount += 1
                case .missing, .failed:
                    break
                }
            } else {
                queue.append((url: URL(fileURLWithPath: start, isDirectory: true), depth: 0))
            }
        }
        var candidates: [Candidate] = []
        var hints: [String: String] = [:]
        var visited: Set<String> = [] // chosen folders may hold one another
        var head = 0 // P8: an index, not `removeFirst()` (O(n) per pop on a queue of thousands)
        while head < queue.count, visited.count < projectSearchLimit, !ctx.progress.isCancelled {
            let (folder, depth) = queue[head]
            head += 1
            let canonical = PathUtils.resolvePartially(PathUtils.normalize(folder.path))
            guard visited.insert(canonical).inserted else { continue }
            switch ctx.list(folder) {
            case .denied:
                deniedCount += 1
                continue
            case .missing, .failed:
                continue
            case .listed(let entries):
                let (found, folderDenied) = dependencyFolders(ctx, in: entries)
                deniedCount += folderDenied
                if !found.isEmpty {
                    let activity = projectActivity(ctx, entries: entries, skipping: Set(found.map(\.0.folder)), project: folder)
                    for (kind, entry) in found {
                        let key = PathUtils.resolvePartially(PathUtils.normalize(entry.url.path))
                        guard hints[key] == nil else { continue }
                        hints[key] = kind.rebuildHint
                        candidates.append(dependencyCandidate(ctx, kind: kind, entry: entry, project: folder, activity: activity))
                    }
                    continue // a project's own sub-folders aren't searched
                }
                guard depth < projectSearchDepth else { continue }
                queue += entries.filter(searchable).map { (url: $0.url, depth: depth + 1) }
            }
        }
        var result = ctx.measure(candidates, info: info, dropEmpty: true)
        result.unreadableCount += deniedCount
        for index in result.items.indices {
            let key = PathUtils.resolvePartially(PathUtils.normalize(result.items[index].url.path))
            result.items[index].rebuildHint = hints[key]
        }
        return result
    }

    /// `names` holds one of `patterns`: an exact name, or any name ending in a "*.ext" pattern.
    static func hasAny(of patterns: Set<String>, in names: [String]) -> Bool {
        names.contains { name in
            patterns.contains(name) || patterns.contains { $0.hasPrefix("*") && name.hasSuffix($0.dropFirst()) }
        }
    }

    /// The dependency folders among a project's entries: a kind's folder, every needed file beside it and a marker
    /// inside. One kind per folder name, the first row that proves it (as in kondo).
    static func dependencyFolders(_ ctx: CleanupContext, in entries: [ListedEntry]) -> (found: [(DependencyKind, ListedEntry)], denied: Int) {
        let names = entries.map(\.name)
        // P8: one pass over the entries; the ~50 kinds then look their folder up by name.
        var folders: [String: ListedEntry] = [:]
        for entry in entries where entry.isDirectory && !entry.isSymlink && folders[entry.name] == nil {
            folders[entry.name] = entry
        }
        var taken: Set<String> = []
        var deniedFolders: Set<String> = []
        var found: [(DependencyKind, ListedEntry)] = []
        for kind in dependencyKinds {
            guard !taken.contains(kind.folder), !deniedFolders.contains(kind.folder),
                  let entry = folders[kind.folder],
                  kind.needs.allSatisfy({ hasAny(of: $0, in: names) }) else { continue }
            switch ctx.list(entry.url) {
            case .listed(let inside):
                if hasAny(of: kind.marker, in: inside.map(\.name)) {
                    taken.insert(kind.folder)
                    found.append((kind, entry))
                }
            case .denied:
                deniedFolders.insert(kind.folder)
            case .missing, .failed:
                break
            }
        }
        return (found, deniedFolders.count)
    }

    /// Ticked only when ticking is on, the kind is safe and (CocoaPods) the lockfiles agree; the age rule then decides.
    static func dependencyCandidate(_ ctx: CleanupContext, kind: DependencyKind, entry: ListedEntry, project: URL,
                                    activity: Date?) -> Candidate {
        let settings = ctx.options.settings
        let upToDate = kind.sameAs.map { pair in
            FileManager.default.contentsEqual(atPath: entry.url.appendingPathComponent(pair.inside).path,
                                              andPath: project.appendingPathComponent(pair.beside).path)
        } ?? true
        let ticks = settings.tickDependencies && kind.risk == .safe && upToDate
        let detail = upToDate ? kind.detail : kind.sameAs.map { "\($0.beside) changed since the last install" }
        var traits = ItemTraits(title: "\(project.lastPathComponent) · \(kind.title)", detail: detail,
                                risk: ticks ? .safe : .review,
                                staleAfter: ticks ? settings.dependencyStale : nil, lastUsed: activity)
        traits.project = project.path
        return Candidate(url: entry.url, allowedRoot: project, isDirectory: true, modified: entry.modified, traits: traits)
    }

    /// The latest sign of work on a project: its top-level entries (dependency folders aside) and git's log of commits
    /// and checkouts. Not `.git` itself or its index: any tool that runs `git status` (an editor, a prompt, an agent)
    /// rewrites those without anyone working on the project.
    static func projectActivity(_ ctx: CleanupContext, entries: [ListedEntry], skipping: Set<String>,
                                project: URL) -> Date? {
        var dates = entries.filter { !skipping.contains($0.name) && $0.name != ".git" }.map(\.modified)
        if let log = try? project.appendingPathComponent(".git/logs/HEAD")
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate { dates.append(log) }
        return dates.max()
    }

    /// Temporary folders a developer tool unpacks and leaves behind when it stops early. Ticked when older than an hour.
    static func toolLeftovers(_ ctx: CleanupContext) -> CategoryResult {
        ctx.childItems(of: ctx.roots.home(".cache/frida"), info: CleanupCatalog.toolLeftovers, permission: .fullDiskAccess) {
            entry in
            guard entry.isDirectory, !entry.isSymlink, entry.name.hasPrefix("frida-") else { return nil }
            return ItemTraits(title: "Frida · \(entry.name)", staleAfter: leftoverStale)
        }
    }

    /// XcodeBuildMCP's build data, one folder per project ("Name-1a2b3c4d5e6f"). Ticked like Xcode's (30 days unbuilt
    /// unless changed).
    static func xcodeBuildMCPData(_ ctx: CleanupContext) -> CategoryResult {
        var result = ctx.childItems(of: ctx.roots.home("Library/Developer/XcodeBuildMCP/workspaces"),
                                    info: CleanupCatalog.xcodeBuildData, permission: .fullDiskAccess) { entry in
            guard entry.isDirectory, !entry.isSymlink else { return nil }
            return ItemTraits(title: "XcodeBuildMCP · \(projectName(entry.name))",
                              staleAfter: ctx.options.settings.buildDataStale)
        }
        for index in result.items.indices {
            result.items[index].rebuildHint = "XcodeBuildMCP rebuilds on next build"
        }
        return result
    }

    /// "Birthdays-b0dbc8040ecd" → "Birthdays".
    static func projectName(_ folder: String) -> String {
        guard let dash = folder.lastIndex(of: "-") else { return folder }
        let suffix = folder[folder.index(after: dash)...]
        return suffix.count == 12 && suffix.allSatisfy(\.isHexDigit) ? String(folder[..<dash]) : folder
    }
}
