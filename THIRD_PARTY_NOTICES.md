# Third-party notices

Housekeeper packages [Sparkle](https://github.com/sparkle-project/Sparkle) 2.9.6 (MIT) for secure automatic updates.
Its copyright and licence notices are shipped in `Resources/Sparkle-LICENSE.txt` and the app bundle. Sparkle contains
its own third-party notices there. No other third-party runtime dependency is used.

Since M19 (2026-10-21), the project owner allows learning from permissively licensed open-source projects. Commercial
cleaners remain off-limits. The projects below were read, and some of their **ideas** were re-implemented in
Housekeeper's own code; no source file was copied. They are credited here with their licences. The research notes,
with short quoted excerpts and file references, are kept in the project's private development notes.

| Project | Licence | Copyright | Idea used in Housekeeper |
|---|---|---|---|
| [fclones](https://github.com/pkolaczk/fclones) | MIT | (c) 2020 Piotr Kołaczkowski | Hash cache between runs, keyed by file identity (`ContentMemo`); largest files hashed first; small head/tail reads (`ContentHasher`) |
| [dskDitto](https://github.com/jdefrancesco/dskDitto) | Apache-2.0 | jdefrancesco | Small sample reads before full hashing (`ContentHasher.edge`) |
| [PureMac](https://github.com/momenbasel/PureMac) | MIT | (c) 2026 PureMac Contributors | File-identity key for cached hashes (`ContentMemo`); M24b: CloudKit and `com.apple.bird` reserved in User Caches |
| [Pow](https://github.com/EmergeTools/Pow) | MIT | (c) 2023 Emerge Tools, Inc. | M25: one-shot shine across a progress fill per item (`SweepBand`), the expanding ping (`WorkingHero`), the short failure shake (`shake(on:)`) |
| [Vortex](https://github.com/twostraws/Vortex) | MIT | (c) 2024 Paul Hudson | M25: one paused `TimelineView` plus a `Canvas` that draws every frame of an effect (`WorkingHero` radar, `SparkBurst`) |
| [WonderBox](https://github.com/jasonwong1991/WonderBox) | MIT | (c) 2026 jasonwong1991 | Reuse the scan's size when moving (`TrashRequest.knownBytes`); container owner from macOS metadata (`containerIdentifier`). M24b: identifiers from inside an app's bundle, container metadata for the uninstaller, vendor-leaf probes, the shared-folder list (`BundleComponents`, `ContainerMetadata`, `ComponentFinder`) |
| [AppWipe](https://github.com/kobak/AppWipe) | MIT | (c) 2026 kobak | M24b: app groups from the signature's entitlements, a shared group is never safe, `id-` as a child separator (`CodeSignature`, `ComponentFinder`) |
| [uninstally](https://github.com/gostonx/uninstally) | MIT | (c) 2026 Codenta | M24b: helper and XPC identifiers read from inside the bundle (`BundleComponents`) |
| [diskwise](https://github.com/DreamOfXM/diskwise) | Apache-2.0 (no copyright line in its LICENSE; author DreamOfXM) | DreamOfXM | M24b: a Team ID in front of an app's own bundle ID is ignored (`strippingTeamIDPrefix`) |
| [uninstaller](https://github.com/erikstam/uninstaller) | Apache-2.0 (no copyright line in its LICENSE; author erikstam) | erikstam | M24b: its per-app recipes served as test evidence only (`ApplicationsVendorCaseTests`); no code or list was taken |
| [Sparkle](https://github.com/sparkle-project/Sparkle) | MIT | (c) Sparkle contributors; see bundled notice | Signed appcast downloads, update verification and installation UI (`SparkleUpdateController`) |
| [Stats](https://github.com/exelban/stats) | MIT | (c) 2019 Serhiy Mytrovtsiy | Sample popup-only data while shown; timer leeway; volume capacity only for candidate drives (`CompanionLiveModel`, `ExternalDrives`). M20: CPU tick deltas, IOAccelerator GPU statistics and the read-only SMC protocol for temperatures and fans (`SystemVitals`, `SMCSensors`) |
| [mac-cleanup-py](https://github.com/mac-cleanup/mac-cleanup-py) | Apache-2.0 | mac-cleanup contributors | Poetry, Composer, NuGet and Android cache locations (`CleanupRules`) |
| [cleanzo](https://github.com/echoVic/cleanzo) | MIT | (c) 2026 echoVic | M24b: one `lsof` of open files right before moving, an item with an open path beneath it stays in place (`OpenFiles`); Crashpad queue folders kept apart from `settings.dat`; JetBrains and offline-music caches reserved; tool-cache paths (`CleanupRules`) |
| [mac-cleanup-go](https://github.com/2ykwang/mac-cleanup-go) | MIT | (c) 2022- Daniel Moran (as written in its LICENSE) | M24b: the process-lock idea with the tool's name in the reason (`OpenFiles`); project cache kinds cross-checked (`dependencyKinds`); browser cache roots, QuickLook thumbnails as safe, Gradle, rustup, Flutter and Go tool paths (`CleanupRules.toolCaches`) |
| [czkawka](https://github.com/qarmin/czkawka) (czkawka_core only) | MIT | (c) 2020-2026 Rafał Mikrut | M24b: Similar Images hash the mirrored picture too; Empty Folders resolved bottom-up after the walk, top-most only; zero-byte files (`SimilarImages`, `EmptyFolders`) |
| [imagehash](https://github.com/JohannesBuchner/imagehash) | BSD-2-Clause | (c) 2013-2022 Johannes Buchner | M24b: pHash (grey 32×32, 2-D DCT, top-left 8×8, bit = above the median) as a gate on dHash matches (`PerceptualHash`) |
| [kondo](https://github.com/tbillington/kondo) | MIT | (c) 2020 Trent Billington | M24b: marker-file to artifact-folder table, first marker wins (`CleanupSources.dependencyKinds`) |
| [npkill](https://github.com/voidcosmos/npkill) | MIT | (c) 2025 Estefanía García Gallardo and Juan Torres Gómez | M24b: Node build-cache kinds; dist, coverage, out and public are never listed |
| [machkit](https://github.com/rhevorn/machkit) | MIT | (c) 2026 Pong | M24b: `simctl` through `/var/db/xcode_select_link`, never `xcrun`, and the unavailable-device rule (`SimulatorList`); browser caches one level below Application Support, Service Worker cache folders, app-private Logs folders (`WebCaches`, `appSupportLogs`) |
| [LittleClean](https://github.com/leibnizli/LittleClean) | MIT | (c) 2026 LittleClean | M24b: simulator device scan (`SimulatorSources`); Chrome profile folder names (`browserCandidates`) |
| [XcodeClean](https://github.com/GodL/XcodeClean) | MIT | (c) 2020 GodL | M24b: XCTestDevices, XCPGDevices and CoreSimulator dyld caches (`simulatorClones`, `simulatorDyldCaches`) |
| [xcode-clean.sh](https://github.com/niklasberglund/xcode-clean.sh) | MIT | (c) 2016 Niklas Berglund | M24b: the same simulator folders |
| [Vervain](https://github.com/yakupbulbul/Vervain) | MIT | (c) 2026 Yakup Bülbül | M24b: Xcode's cache as rebuildable, Keras and GPT4All model folders, DocumentationCache and IB Support (`CleanupRules`) |
| [macos-disk-cleanup](https://github.com/himynameisben/macos-disk-cleanup) | MIT | (c) 2026 Ben | M24b: Chrome's Gemini Nano model folder (`CleanupRules.models`) |
| [ClearDisk](https://github.com/bysiber/cleardisk) | MIT | (c) 2026 Kadir Can Ozden | M24b: developer tool cache catalogue (`CleanupRules.toolCaches`) |

Also read without anything taken (see the research notes for why): OpenDisk (MIT), gdu (MIT), parallel-disk-usage
(Apache-2.0), Burrow (MIT; its engine is FSL-1.1 and was not read), MacSai (BSD-3-Clause), MacSift (MIT) and
mac-cleaner-cli (MIT); for M24b: mac-cleanup-sh (MIT) and cargo-sweep (MIT). Checked and
rejected on their licence before any code was read: Pearcleaner (Apache-2.0 with the Commons Clause), Mole (GPL-3.0),
xcode-dev-cleaner and XcodeCleaner (GPL-3.0), dupeGuru and GrandPerspective (GPL).
