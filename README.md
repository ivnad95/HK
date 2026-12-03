# Housekeeper Free

**Your Mac. Your Space. Your Control.**

Housekeeper is a free, native macOS cleaner that puts you in charge of what leaves your Mac. Review storage and cleanup candidates, choose what to reclaim, and send it to the Trash with Undo — no silent deletes, no account, and no subscription required.

[![Download for macOS](https://img.shields.io/badge/Download-macOS-2563eb?logo=apple&logoColor=white)](https://housekeeper-mac.pages.dev/)
[![Housekeeper Pro](https://img.shields.io/badge/Housekeeper%20Pro-Explore-5366a5)](https://housekeeper-mac.pages.dev/#pro)
[![Licence: non-commercial source-available](https://img.shields.io/badge/Licence-Non--commercial%20source--available-6b7280)](LICENSE)
[![Platform: macOS 14+](https://img.shields.io/badge/Platform-macOS%2014%2B%20%C2%B7%20Apple%20silicon%20%C2%B7%20Intel%20pending-111827?logo=apple&logoColor=white)](https://housekeeper-mac.pages.dev/)

> **Free edition, source-available.** Build it, inspect it, change it and share it for personal, non-commercial use. Housekeeper Pro is an optional, separate proprietary upgrade. [Licence in plain words ↓](#licence-in-plain-words)

## Why Housekeeper

- **Cleanup starts with a review.** The full Cleanup flow lets you inspect items before anything goes to the Trash, and risky categories — device backups, Downloads, look-alike photos, local AI models — start unselected. Menu-bar Quick Clean is narrower: it offers only preselected safe categories, shows a category summary and total size, and still asks for confirmation.
- **Trash and Undo, not delete.** Items go to the Trash through one guarded path and are recorded in History, so they can be put back while they are still there.
- **A scanner that never changes your files.** A scan does not modify the files it inspects; Housekeeper may cache file hashes in its own data folder. Every action is checked against the fixed deny list of system and personal locations in `PathGuard`.
- **Native SwiftUI.** No Electron, no telemetry, no background uploads; network use is limited to update checks and optional Pro licence checks.
- **Works offline.** Cleaning, storage and monitoring features do not require an account.

## What you get for free

| Module | What it does |
| --- | --- |
| **System Overview** | Start with a guided review of clutter and storage. |
| **Storage Atlas** | Explore how folders and files use disk space. |
| **File Explorer** | Find duplicates, similar photos, and large or old files. |
| **Reclaim** | Review caches, logs and other cleanup candidates. |
| **Resource Monitor** | Run maintenance tasks and review login and background items. |
| **Privacy & Integrity** | Review privacy traces and permissions. |
| **App Manager** | Review installed applications and their leftovers. |
| **Recovery Centre** | Review recorded Trash moves and restore items where possible. |

Housekeeper requires macOS 14 or later. Module names follow the current app; the published source snapshot may use earlier labels. The screenshots below are from the current Free build and use Housekeeper's synthetic test fixture; no personal files are shown.

## Screenshots

| **File Explorer** | **Reclaim** |
| --- | --- |
| ![File Explorer showing large, duplicate and similar files](docs/screens/free/file-explorer.jpg) | ![Reclaim scan results with categories selected for review](docs/screens/free/reclaim-results.jpg) |
| **Resource Monitor** | **Privacy & Integrity** |
| ![Resource Monitor showing maintenance and login item review](docs/screens/free/resource-monitor.jpg) | ![Privacy & Integrity showing browser, Wi-Fi and permission review](docs/screens/free/privacy-integrity.jpg) |

## Housekeeper Pro

The Free app stays free. Pro adds the long view, for people who want to understand how storage changes over time:

| Pro feature | What it adds |
| --- | --- |
| **Time Lens** | Replays what changed between scans and what is growing. |
| **Watchdog** | Spots new permissions and background items. |
| **Automation** | Preview-first clean-ups with Undo. |
| **Space Plan** | Tell it how much space you need back, and it plans the route. |
| **Waste Map** | Shows exactly where the reclaimable bytes live. |

- **Try every Pro feature free for 14 days in the app** — no account, no card.
- **Founder's Edition — £29 one-time.** Permanent access to the purchased major version, activation on up to two Macs, limited to the first 100 purchasers.
- **Pro subscription** — options, availability and billing management are on the [Housekeeper Pro page](https://housekeeper-mac.pages.dev/#pro).
- Checkout may be closed while a release is being verified; the [Pro page](https://housekeeper-mac.pages.dev/#pro) always shows what is live right now.

Pro source code and Pro services are not part of this repository. The [licence](#licence-in-plain-words) covers the Free edition only.

## Support Housekeeper

Housekeeper Free is built by a small independent team. If it saved you time, you can support development or send a one-off donation:

[![Sponsor development](https://img.shields.io/badge/Sponsor-Support%20development-c53e86)](https://housekeeper-mac.pages.dev/#support-project)
[![Star the repository](https://img.shields.io/github/stars/ivnad95/HK?label=Star%20the%20repo&color=yellow)](https://github.com/ivnad95/HK)
[![Report a bug](https://img.shields.io/badge/Report%20a%20bug-GitHub%20issues-2ea44f?logo=github&logoColor=white)](https://github.com/ivnad95/HK/issues/new)

- **Sponsorship** — [enquire about sponsoring Housekeeper](mailto:info@hubseo.dev?subject=Sponsor%20Housekeeper).
- **One-off donation** — [request donation details](mailto:info@hubseo.dev?subject=One-off%20Housekeeper%20donation).

Every report, fix and star helps.

## Install on macOS

Open **Apple menu → About This Mac** to check whether your Mac uses Apple silicon or an Intel processor.

| Mac | Download availability |
| --- | --- |
| Apple silicon (M-series) | Current published disk image; see the [official download page](https://housekeeper-mac.pages.dev/). |
| Intel | Public installer pending release verification; do not use the Apple silicon image on Intel. |

1. Visit the [official download page](https://housekeeper-mac.pages.dev/) and check the listed compatibility.
2. Open the DMG, drag Housekeeper into Applications and eject the disk image.
3. Open Housekeeper from Applications. If macOS shows a security warning, review it in **System Settings → Privacy & Security**. Do not disable Gatekeeper or bypass warnings for untrusted downloads.

On an Apple silicon Mac you can also download and open the disk image from Terminal:

```sh
dmg="$HOME/Downloads/Housekeeper.dmg"
curl --fail --location --proto '=https' --proto-redir '=https' \
  --output "$dmg" https://housekeeper-mac.pages.dev/Housekeeper.dmg &&
  open "$dmg"
```

## Build from source

Build on a Mac with Xcode 26 and the macOS 26 SDK; the compiled app targets macOS 14 or later.

```sh
swift test
swift build -c release
```

Several suites move disposable fixture files through the real Trash, so entries can appear there during a test run. `swift test --skip TrashServiceTests` skips only that dedicated suite; no single skip flag guarantees a run that never touches the Trash. Use a disposable macOS account or a virtual machine when the Trash must stay untouched.

The package is a Swift Package, not an Xcode project. `scripts/bundle-dev.sh` produces a development app in `build/dev/`; `scripts/bundle.sh` produces the release app and runs the development-code exclusion checks. The release, signing and notarisation scripts in `scripts/` need an Apple developer identity and notarisation credentials. `swift build` does not run them, and they are not needed to build or use the app.

## Safety

- **Scans never change your files.** A scan does not create, rename, modify or delete anything it inspects. Housekeeper may cache file hashes in its own data folder, never inside the places it scans.
- **One removal path.** Every item Housekeeper moves goes through `TrashService` → `PathGuard` → the Trash, and is recorded in the undo ledger.
- **Protected locations stay protected.** System folders, Keychains, Messages, Mail (except Mail Downloads), Photos libraries and Housekeeper's own data are on a fixed deny list.
- **Emptying the Trash is permanent.** It removes everything in the Trash, including items Housekeeper did not move, and cannot be undone. Keep a backup of anything important.

## Contributing

You can fork Housekeeper Free, make non-commercial improvements and open a pull request. Forks and pull requests must stay non-commercial, and unofficial builds must be marked as unofficial. See [CONTRIBUTING.md](CONTRIBUTING.md) before you start, and read [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for bundled components such as Sparkle.

For a security issue or an accidentally exposed credential, contact info@hubseo.dev privately rather than opening an issue.

## Licence in plain words

- **You can** download, inspect, build, modify and share Housekeeper Free for personal and other non-commercial use, including publishing a fork and submitting fixes.
- **You cannot** sell it, use it inside a business, or ship it in a paid product or service without written permission. Commercial licensing: [info@hubseo.dev](mailto:info@hubseo.dev?subject=Housekeeper%20commercial%20licence).
- **Keep the notices.** Attribution and licence notices stay with every copy, changes must be identified, and the Housekeeper and HubSEO names and logos remain their owners' trade marks.
- **Pro stays proprietary.** Housekeeper Pro and its services are outside this licence.

That summary is not a substitute for the terms: read the full [Housekeeper Free Non-Commercial Source Licence](LICENSE). Earlier GPL-3.0 grants for previously distributed copies remain valid.

## Acknowledgements

Housekeeper Free includes [Sparkle](https://sparkle-project.org/) for updates. Third-party components remain under their own licences; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

Housekeeper and HubSEO are trade marks of their respective owners.
