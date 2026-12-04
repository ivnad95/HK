<p align="center">
  <img src="https://housekeeper-mac.pages.dev/images/app-icon.png" width="96" height="96" alt="Housekeeper app icon">
</p>

<h1 align="center">Housekeeper Free</h1>

<p align="center"><strong>Reclaim space on your Mac. See what changes first.</strong></p>

<p align="center">
  A native macOS cleaner for storage, duplicate files and app leftovers.<br>
  Review what it finds, choose what to move to the Trash, and undo supported moves.
</p>

<p align="center">
  <a href="#build-from-source"><strong>Build from source</strong></a> ·
  <a href="https://github.com/ivnad95/HK/releases/tag/free-preview-0a1a8fc">Universal DMG preview</a> ·
  <a href="https://housekeeper-mac.pages.dev/">Product site</a>
</p>

<p align="center">
  <a href="#build-from-source"><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-142524?logo=apple&amp;logoColor=white"></a>
  <a href="#build-from-source"><img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Mac-Apple%20silicon%20%2B%20Intel-245854"></a>
  <a href="LICENSE"><img alt="Non-commercial source-available licence" src="https://img.shields.io/badge/Licence-Non--commercial-48655D"></a>
</p>

> **Build from source for everyday use.** The universal DMG is a preview for Apple silicon and Intel. It is ad-hoc signed and not notarised; macOS may block it. Do not bypass macOS security warnings.

<p align="center">
  <img src="docs/screens/macbook/01-home.webp" alt="Home screen shown on a MacBook" width="1000">
</p>

*MacBook mockups illustrate the Housekeeper redesign with sample data.*

<details>
<summary>Explore the other eight Free screens</summary>
<br>

<p align="center">
  <img src="docs/screens/macbook/02-reclaim.webp" alt="Reclaim screen shown on a MacBook" width="420">
  <img src="docs/screens/macbook/03-storage-atlas.webp" alt="Storage Atlas screen shown on a MacBook" width="420">
</p>

<p align="center">
  <img src="docs/screens/macbook/04-file-explorer.webp" alt="File Explorer screen shown on a MacBook" width="420">
  <img src="docs/screens/macbook/05-app-manager.webp" alt="App Manager screen shown on a MacBook" width="420">
</p>

<p align="center">
  <img src="docs/screens/macbook/06-resource-monitor.webp" alt="Resource Monitor screen shown on a MacBook" width="420">
  <img src="docs/screens/macbook/07-privacy-and-integrity.webp" alt="Privacy & Integrity screen shown on a MacBook" width="420">
</p>

<p align="center">
  <img src="docs/screens/macbook/08-recovery-history.webp" alt="Recovery History screen shown on a MacBook" width="420">
  <img src="docs/screens/macbook/09-menu-bar-settings.webp" alt="Menu Bar Settings screen shown on a MacBook" width="420">
</p>

</details>

## What you can do

| Feature | What you'll see |
| --- | --- |
| **System Overview** | Start with a guided review of clutter and storage. |
| **Storage Atlas** | Explore where space goes, folder by folder. |
| **File Explorer** | Find duplicates, look-alike photos, and large or old files. |
| **Reclaim** | Review caches, logs and other cleanup candidates. |
| **Resource Monitor** | Run maintenance tasks and review login and background items. |
| **Privacy & Integrity** | Review privacy traces and permissions. |
| **App Manager** | Inspect installed apps and their leftovers. |
| **Recovery Centre** | Review moves to the Trash and restore items where possible. |

Housekeeper is built in SwiftUI. Free features work offline without an account or subscription. The Free app has no telemetry or background uploads; it uses the network for update checks only.

## Build from source

See the [getting-started guide](docs/Getting-Started.md) for setup, safe cleanup, and troubleshooting.

On your build Mac, install **Xcode 26** with the **macOS 26 SDK**. The app targets **macOS 14 or later**. You don't need a paid Apple Developer Program membership to build or run it locally.

```sh
git clone https://github.com/ivnad95/HK.git
cd HK
./scripts/bundle.sh
```

To install the local build in **Applications**, quit any running copy of Housekeeper and run this from the `HK` folder:

```sh
app=/Applications/Housekeeper.app
if [ -e "$app" ] || [ -L "$app" ]; then
  printf '%s\n' 'Housekeeper already exists in Applications; nothing was overwritten.'
else
  codesign --verify --deep --strict build/Housekeeper.app &&
  ditto build/Housekeeper.app "$app" &&
  codesign --verify --deep --strict "$app" &&
  open "$app"
fi
```

To update an existing copy, quit the app and use Finder to replace it with the new `build/Housekeeper.app`. If you enable Full Disk Access, select the copy you actually run from **Applications** and reopen it. This process does not bypass macOS protections.

The bundle script builds the release flavour and checks that development-only code is excluded. Distribution signing and notarisation are separate from a local build.

To run the test suite, use `swift test --no-parallel`. Several tests move disposable fixtures through the real Trash. Run the suite in a disposable macOS account or a virtual machine if you need to leave your Trash untouched.

### Optional DMG preview

[Download the universal DMG preview](https://github.com/ivnad95/HK/releases/download/free-preview-0a1a8fc/HouseKeeper-Free-universal-preview.dmg) or see the [prerelease notes and SHA-256 checksum](https://github.com/ivnad95/HK/releases/tag/free-preview-0a1a8fc). This ad-hoc signed, non-notarised preview is separate from the Pro installer. If macOS refuses to open it, use the source-build instructions above.

## How cleanup stays in your hands

- **Review first.** Reclaim lists candidates before anything moves. iPhone and iPad backups, local AI models and look-alike photos are left for you to review. Menu-bar Quick Clean is limited to preselected, safer categories, shows its summary first and still asks for confirmation.
- **Scanning doesn't change the files it inspects.** Housekeeper may cache file hashes in its own data folder, not in the places it scans.
- **One guarded path to the Trash.** File moves pass through `TrashService` → `PathGuard` and are recorded for Undo. System folders, Keychains, Messages, Mail (except Mail Downloads), Photos libraries and Housekeeper’s data are protected.
- **Emptying the Trash is permanent.** It also removes anything placed there outside Housekeeper. Keep a backup of important files.

## Free and Pro are separate

This repository contains Housekeeper Free only. **Housekeeper Pro** is an optional proprietary upgrade that adds Time Lens storage history, Watchdog alerts, preview-first Automation, Space Plan and Waste Map. Pro source code and services are not included. See the [Housekeeper Pro page](https://housekeeper-mac.pages.dev/#pro) for current availability, pricing and billing.

<details>
<summary>Preview the three Pro screens</summary>
<br>

<p align="center">
  <img src="docs/screens/macbook/10-pro-studio.webp" alt="HouseKeeper Studio (Pro) screen shown on a MacBook" width="275">
  <img src="docs/screens/macbook/11-system-timeline.webp" alt="System Timeline (Pro) screen shown on a MacBook" width="275">
  <img src="docs/screens/macbook/12-pro-licence-and-trial.webp" alt="Licence & Trial (Pro) screen shown on a MacBook" width="275">
</p>

</details>

## Support and contribute

- [Report a bug](https://github.com/ivnad95/HK/issues/new) or [star the repository](https://github.com/ivnad95/HK) if it helped.
- [Enquire about sponsorship](mailto:info@hubseo.dev?subject=Sponsor%20Housekeeper) or [request one-off donation details](mailto:info@hubseo.dev?subject=One-off%20Housekeeper%20donation). See also the [support section](https://housekeeper-mac.pages.dev/#support-project).
- Before submitting a fix, read [CONTRIBUTING.md](CONTRIBUTING.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Forks and pull requests must stay non-commercial; mark unofficial builds as unofficial.
- For a security issue or exposed credential, email [info@hubseo.dev](mailto:info@hubseo.dev) privately instead of opening an issue.

## Licence in plain words

- **You can** download, inspect, build, modify and share Housekeeper Free for personal and other non-commercial use, including publishing a fork and submitting fixes.
- **You cannot** sell it, use it inside a business, or ship it in a paid product or service without written permission. For commercial licensing, [contact us](mailto:info@hubseo.dev?subject=Housekeeper%20commercial%20licence).
- **Keep the notices.** Attribution and licence notices stay with every copy. Identify changes and mark unofficial builds and forks. The Housekeeper and HubSEO names and logos remain their owners’ trade marks.
- **Pro stays proprietary.** Housekeeper Pro and its services are outside this licence.

Read the full [Housekeeper Free Non-Commercial Source Licence](LICENSE). Earlier GPL-3.0 grants for previously distributed copies remain valid.

## Acknowledgements

Housekeeper Free includes [Sparkle](https://sparkle-project.org/) for updates. Third-party components remain under their own licences; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Housekeeper and HubSEO are trade marks of their respective owners.
