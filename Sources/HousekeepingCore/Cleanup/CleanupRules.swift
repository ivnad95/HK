import Foundation

/// Fixed, well-known locations (relative to home). Every entry is optional; missing paths are skipped.
/// Sources: each tool's public documentation of its default cache or model folder.
enum CleanupRules {
    struct Rule: Sendable {
        /// Folder that must contain the items (the path guard's allowed root).
        let root: String
        /// Item path relative to `root`; nil = list the children of `root` as items.
        let item: String?
        /// The tool or app, shown as the owner.
        let title: String
        var detail: String? = nil
        var risk: Risk = .review
        /// M24b: the app that writes here, so `OpenOwners` holds the item back while it runs.
        var ownerBundleID: String? = nil
        /// M24b: ticked once nothing inside changed for this long (logs and temporary files only).
        var staleAfter: TimeInterval? = nil

        /// Traits of the named item, or of one child when the rule lists the root's children.
        func traits(ofChild child: Bool) -> ItemTraits {
            ItemTraits(title: child ? nil : title, detail: child ? (detail ?? title) : detail,
                       ownerBundleID: ownerBundleID, ownerName: title, risk: risk, staleAfter: staleAfter)
        }
    }

    static let chromeID = "com.google.Chrome"
    /// Logs and temporary files untouched for this long are ticked.
    static let logStale: TimeInterval = 30 * 86_400

    static let models: [Rule] = [
        Rule(root: ".ollama", item: "models", title: "Ollama"),
        Rule(root: ".lmstudio/models", item: nil, title: "LM Studio"),
        Rule(root: ".cache/lm-studio/models", item: nil, title: "LM Studio"),
        Rule(root: ".cache/huggingface/hub", item: nil, title: "Hugging Face"),
        Rule(root: ".cache/torch", item: "hub", title: "PyTorch Hub"),
        Rule(root: ".cache/whisper", item: nil, title: "Whisper"),
        // M24b: ideas from macos-disk-cleanup and Vervain (both MIT). Chrome's is held back while Chrome runs.
        Rule(root: "Library/Application Support/Google/Chrome", item: "OptGuideOnDeviceModel", title: "Chrome",
             detail: "Gemini Nano; Chrome downloads it again when a feature needs it", ownerBundleID: chromeID),
        Rule(root: ".keras", item: "models", title: "Keras", detail: "Downloaded again when a model is loaded"),
        Rule(root: "Library/Application Support/nomic.ai", item: "GPT4All", title: "GPT4All"),
    ]

    /// Folders in Application Support whose Chrome-engine caches count as AI clutter (see `WebCaches`).
    static let aiAppFolders: Set<String> = ["Claude", "Cursor", "Windsurf", "LM Studio"]

    /// AI app files that aren't web caches.
    static let aiAppExtras: [Rule] = aiAppFolders.sorted().map {
        Rule(root: "Library/Application Support/\($0)", item: "logs", title: $0, detail: "Logs")
    } + [Rule(root: ".codex", item: "log", title: "Codex CLI", detail: "Logs")]

    private static let refetched = "Downloaded again on the next install"

    /// Package-manager download caches. Never ticked: clearing them costs a full re-download.
    static let packageCaches: [Rule] = [
        Rule(root: ".npm", item: "_cacache", title: "npm", detail: refetched),
        Rule(root: ".yarn/berry", item: "cache", title: "Yarn", detail: refetched),
        Rule(root: "Library/Caches", item: "Yarn", title: "Yarn", detail: refetched),
        Rule(root: "Library/pnpm", item: "store", title: "pnpm", detail: "Linked into your projects; shared files stay until no project uses them"),
        Rule(root: ".pnpm-store", item: nil, title: "pnpm", detail: "Linked into your projects; shared files stay until no project uses them"),
        Rule(root: ".bun/install", item: "cache", title: "Bun", detail: refetched),
        Rule(root: ".cache", item: "uv", title: "uv", detail: refetched),
        Rule(root: ".cache", item: "pip", title: "pip", detail: refetched),
        Rule(root: "Library/Caches", item: "pip", title: "pip", detail: refetched),
        Rule(root: ".cargo/registry", item: "cache", title: "Cargo", detail: refetched),
        Rule(root: ".cargo/registry", item: "src", title: "Cargo", detail: "Unpacked sources; unpacked again on the next build"),
        Rule(root: "go/pkg", item: "mod", title: "Go", detail: "Module cache; downloaded again on the next build"),
        Rule(root: "Library/Caches", item: "go-build", title: "Go", detail: "Build cache; the next build takes longer"),
        Rule(root: ".gradle", item: "caches", title: "Gradle", detail: refetched),
        Rule(root: ".gradle/wrapper", item: "dists", title: "Gradle", detail: "Gradle versions downloaded by projects"),
        Rule(root: ".m2", item: "repository", title: "Maven", detail: "Also holds anything you installed locally with mvn install"),
        Rule(root: "Library/Caches", item: "CocoaPods", title: "CocoaPods", detail: refetched),
        Rule(root: "Library/Caches", item: "org.swift.swiftpm", title: "Swift Package Manager", detail: refetched),
        Rule(root: "Library/Caches", item: "node-gyp", title: "node-gyp", detail: "Node headers for native modules; downloaded again when needed"),
        Rule(root: "Library/Caches", item: "Homebrew", title: "Homebrew", detail: refetched),
        Rule(root: "Library/Caches", item: "ms-playwright", title: "Playwright", detail: "Browsers downloaded for tests; installed again by playwright install"),
        Rule(root: "Library/Caches", item: "deno", title: "Deno", detail: refetched),
        Rule(root: "Library/Caches", item: "electron", title: "Electron", detail: refetched),
        Rule(root: "Library/Caches", item: "electron-builder", title: "electron-builder", detail: refetched),
        // M19, from mac-cleanup-py (Apache-2.0) and the cleaner reports. Poetry keeps project environments inside its
        // cache folder, which User Caches used to tick; it's claimed here, and nothing in Package Caches is ticked.
        Rule(root: "Library/Caches/pypoetry", item: "cache", title: "Poetry", detail: refetched),
        Rule(root: "Library/Caches/pypoetry", item: "artifacts", title: "Poetry", detail: refetched),
        Rule(root: "Library/Caches/pypoetry", item: "virtualenvs", title: "Poetry",
             detail: "Project environments; poetry install recreates them"),
        Rule(root: "Library/Caches", item: "composer", title: "Composer", detail: refetched),
        Rule(root: ".npm", item: "_npx", title: "npx", detail: "Packages npx fetched; fetched again when needed"),
        Rule(root: ".nuget", item: "packages", title: "NuGet", detail: refetched),
        Rule(root: ".cache", item: "yarn", title: "Yarn", detail: refetched),
        Rule(root: ".cache", item: "pnpm", title: "pnpm", detail: refetched),
        Rule(root: ".local/share/pnpm", item: "store", title: "pnpm",
             detail: "Linked into your projects; shared files stay until no project uses them"),
        Rule(root: ".cocoapods", item: "repos", title: "CocoaPods", detail: "Spec repositories; cloned again when needed"),
        Rule(root: ".android", item: "cache", title: "Android SDK", detail: refetched),
    ]

    private static let xcode = "com.apple.dt.Xcode"

    /// M24b Tool Caches & Logs: what developer tools download or rebuild on their own, and the logs and temporary
    /// files they leave. Downloads are never ticked (like Package Caches); logs and temporary folders are ticked when
    /// stale. Paths from mac-cleanup-go, cleanzo, Vervain, PureMac, ClearDisk and macos-disk-cleanup (all MIT).
    static let toolCaches: [Rule] = [
        Rule(root: "Library/Developer/Xcode", item: "DocumentationCache", title: "Xcode", detail: "Documentation index; Xcode rebuilds it", ownerBundleID: xcode),
        Rule(root: "Library/Developer/Xcode/UserData", item: "IB Support", title: "Xcode", detail: "Interface Builder's compiled views; rebuilt when a storyboard opens", ownerBundleID: xcode),
        Rule(root: "Library/Developer/Xcode", item: "iOS Device Logs", title: "Xcode", detail: "Logs copied from your devices; copied again when a device connects", ownerBundleID: xcode),
        Rule(root: ".gradle", item: "daemon", title: "Gradle", detail: "Logs of past Gradle daemons; new ones are written as daemons run", staleAfter: logStale),
        Rule(root: ".android", item: "build-cache", title: "Android SDK", detail: "Build cache; the next build takes longer"),
        Rule(root: ".rustup", item: "downloads", title: "rustup", detail: refetched),
        Rule(root: ".rustup", item: "tmp", title: "rustup", detail: "Temporary files of rustup; cleared on its next run", staleAfter: logStale),
        Rule(root: ".cargo/git", item: "checkouts", title: "Cargo", detail: "Git dependencies unpacked for builds; unpacked again on the next build"),
        Rule(root: ".pub-cache", item: "hosted", title: "Flutter", detail: "Dart packages; pub get downloads them again"),
        Rule(root: "Library/Caches", item: "flutter_engine", title: "Flutter", detail: "Engine builds; downloaded again by the next flutter run"),
        Rule(root: ".cache/node", item: "corepack", title: "Corepack", detail: "Package manager versions; downloaded again when a project needs them"),
        Rule(root: ".cache", item: "puppeteer", title: "Puppeteer", detail: "Browsers downloaded for tests; installed again by npx puppeteer browsers install"),
        Rule(root: ".cache", item: "electron", title: "Electron", detail: refetched),
        Rule(root: "Library/Caches", item: "typescript", title: "TypeScript", detail: "Type packages fetched by the language service; fetched again when needed"),
        Rule(root: ".npm", item: "_logs", title: "npm", detail: "Logs of past npm runs; npm writes new ones", staleAfter: logStale),
        Rule(root: ".cache", item: "ruff", title: "Ruff", detail: "Lint cache; the next run takes longer"),
        Rule(root: ".cache", item: "mypy", title: "mypy", detail: "Type-check cache; the next run takes longer"),
        Rule(root: ".jupyter", item: "runtime", title: "Jupyter", detail: "Connection files of past kernels; Jupyter writes new ones", staleAfter: logStale),
        Rule(root: "Library/Caches", item: "gopls", title: "Go", detail: "Language server cache; rebuilt as you edit"),
        Rule(root: "Library/Caches", item: "golangci-lint", title: "Go", detail: "Lint cache; the next run takes longer"),
        Rule(root: "Library/Caches", item: "goimports", title: "Go", detail: "Import cache; rebuilt on the next run"),
        Rule(root: ".docker/buildx", item: "cache", title: "Docker", detail: "Build cache; the next build takes longer"),
    ]

    static let deviceUpdates: [Rule] = ["iPhone", "iPad", "iPod"].map {
        Rule(root: "Library/iTunes/\($0) Software Updates", item: nil, title: "Finder",
             detail: "Downloaded by Finder for a \($0)", risk: .safe)
    }

    // M24b User Caches rules (junk-rules §4 item 5; ideas from cleanzo, PureMac, Vervain and mac-cleanup-go, all MIT).
    // Lowercased folder names.
    /// Vendor folders several apps write into (JetBrains IDEs; Chrome and Android Studio; Office; Creative Cloud;
    /// Firefox and Thunderbird). Never ticked: one of them may be open, and an IDE's index breaks while it runs.
    static let sharedCacheVendors: Set<String> = ["jetbrains", "google", "microsoft", "adobe", "mozilla"]
    /// Folders that hold data the app can't just rebuild: iCloud sync state, offline music, R project libraries.
    static let dataCacheNames: Set<String> = ["cloudkit", "com.apple.bird", "com.spotify.client", "com.netease.163music",
                                              "com.tencent.qqmusicmac", "org.r-project.r"]
    /// Apple folders that are safe after all: QuickLook thumbnails and Xcode's download cache.
    static let safeAppleCacheNames: Set<String> = ["com.apple.quicklook.thumbnailcache", "com.apple.dt.xcode"]
    static let sharedCacheNote = "Shared by several apps · quit them first"
    static let dataCacheNote = "Holds app data, not only a cache"

    // M24b app logs beside their data (junk-rules §4 item 3; ideas from cleanzo and machkit, both MIT).
    static let appLogFolders: Set<String> = ["logs", "log"] // lowercased
    static let crashpadQueues: Set<String> = ["pending", "completed", "new", "attachments"]
    /// A queue folder with fewer logical bytes holds no report worth listing (Crashpad's own metadata is a few hundred
    /// bytes; allocated size would count a whole block for it).
    static let crashpadMinimumBytes: Int64 = 4_096

    /// Children of ~/Library/Caches that a more specific category reports; User Caches skips them so nothing is
    /// counted twice. Lowercased.
    static let claimedCacheNames: Set<String> = Set((packageCaches + toolCaches).compactMap { rule -> String? in
        let caches = "Library/Caches"
        if rule.root == caches { return rule.item?.lowercased() }
        guard rule.root.hasPrefix(caches + "/") else { return nil }
        return rule.root.dropFirst(caches.count + 1).split(separator: "/").first.map { $0.lowercased() }
    })
}
