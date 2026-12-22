# Housekeeper Free

**Your Mac. Your Space. Your Control.**

Housekeeper is a free, native macOS cleaner that puts you in charge of what leaves your Mac. Review storage and cleanup candidates, choose what to reclaim, and send it to the Trash with Undo — no silent deletes, no account, and no subscription required.

[![Download for macOS](https://img.shields.io/badge/Download-macOS-2563eb?logo=apple&logoColor=white)](https://housekeeper-mac.pages.dev/)
[![Licence: non-commercial source-available](https://img.shields.io/badge/Licence-Non--commercial%20source--available-6b7280)](LICENSE)
[![Platform: macOS 14+ · Apple silicon · Intel pending](https://img.shields.io/badge/Platform-macOS%2014%2B%20%C2%B7%20Apple%20silicon%20%C2%B7%20Intel%20pending-111827?logo=apple&logoColor=white)](https://housekeeper-mac.pages.dev/)

[**Housekeeper Pro** — check the site for current availability](https://housekeeper-mac.pages.dev/#pro)

> **Free edition, source-available.** Build it, inspect it, change it and share it for personal, non-commercial use. Housekeeper Pro is an optional, separate proprietary upgrade. [Licence in plain words ↓](#licence-in-plain-words)

## Why Housekeeper

- **Cleanup starts with a review.** Reclaim lists caches, logs and other candidates before anything goes to the Trash, and leaves iPhone and iPad backups and local AI models for you to review. File Explorer groups duplicates by content, keeping the oldest copy, and leaves look-alike photos for you to choose. Menu-bar Quick Clean is narrower: it offers only preselected safe categories, shows a category summary and total size, and still asks for confirmation.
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

Housekeeper requires macOS 14 or later. Module names follow the current app; the published source snapshot may use earlier labels.

## Screenshots

The captures below are from a current Free app, taken with Housekeeper's synthetic test fixture; no personal files are shown. Further screenshots will follow the next verified build.

![File Explorer duplicate review showing matched document copies](docs/screens/free/file-explorer.jpg?v=576cd751)

*File Explorer: duplicates are matched by content; the oldest copy is kept.*

![Reclaim scan results showing categories and cleanup totals](docs/screens/free/reclaim-results.jpg?v=df7b37b7)

*Reclaim: review the results, then choose what moves to the Trash.*

## Housekeeper Pro

The Free app stays free. Pro adds the long view, for people who want to understand how storage changes over time:

| Pro feature | What it adds |
| --- | --- |
| **Storage timeline** | Replays your storage history: what changed between scans and what is growing. |
| **Watchdog** | Alerts you to new permissions and background items. |
| **Automation** | Preview-first clean-ups with Undo. |
| **Space Plan** | Tell it how much space you need back, and it plans the route. |
| **Storage map** | Shows exactly where the reclaimable bytes live. |

- **Pro is a separate paid app; no free trial is offered.** Activate in the app or from the [Housekeeper Pro page](https://housekeeper-mac.pages.dev/#pro).
- **Pro subscription.** The current price, included Macs and billing terms are on the [Housekeeper Pro page](https://housekeeper-mac.pages.dev/#pro). Check the site for current availability.
- **Founder's Edition, if offered.** Its price, seats and included Macs are on the [Housekeeper Pro page](https://housekeeper-mac.pages.dev/#pro). Check the site for current availability.

Pro source code and Pro services are not part of this repository. The [licence](#licence-in-plain-words) covers the Free edition only.

## Support Housekeeper

If Housekeeper Free saved you time, you can support development or send a one-off donation:

[![Sponsor Housekeeper](https://img.shields.io/badge/Sponsor-Housekeeper-c53e86?logo=githubsponsors&logoColor=white)](https://housekeeper-mac.pages.dev/#support-project)
[![Star the repository](https://img.shields.io/github/stars/ivnad95/HK?label=Star%20the%20repo&color=yellow)](https://github.com/ivnad95/HK)
[![Report a bug](https://img.shields.io/badge/Report%20a%20bug-GitHub%20issues-2ea44f?logo=github&logoColor=white)](https://github.com/ivnad95/HK/issues/new)

- **Sponsorship** — [enquire about sponsoring Housekeeper](mailto:info@hubseo.dev?subject=Sponsor%20Housekeeper).
- **One-off donation** — [request donation details](mailto:info@hubseo.dev?subject=One-off%20Housekeeper%20donation), or use the [support section](https://housekeeper-mac.pages.dev/#support-project) on the site.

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
- **Keep the notices.** Attribution and licence notices stay with every copy, changes must be identified, unofficial builds and forks are marked as such, and the Housekeeper and HubSEO names and logos remain their owners' trade marks.
- **Pro stays proprietary.** Housekeeper Pro and its services are outside this licence.

That summary is not a substitute for the terms: read the full [Housekeeper Free Non-Commercial Source Licence](LICENSE). Earlier GPL-3.0 grants for previously distributed copies remain valid.

## Acknowledgements

Housekeeper Free includes [Sparkle](https://sparkle-project.org/) for updates. Third-party components remain under their own licences; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

Housekeeper and HubSEO are trade marks of their respective owners.
