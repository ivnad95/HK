<p align="center">
  <img src="docs/screens/housekeeper-logo-transparent.png" width="112" height="112" alt="HouseKeeper logo">
</p>

<h1 align="center">Housekeeper Free</h1>

<p align="center">Developer · <a href="https://github.com/ivnad95">@ivnad95</a></p>

<p align="center"><strong>Reclaim space on your Mac. See what changes first.</strong></p>

<p align="center">
  A free CleanMyMac alternative for macOS focused on storage cleanup, duplicate files and app leftovers.<br>
  Review what it finds, choose what to move to the Trash, and undo supported moves.
</p>

<p align="center">
  <a href="#install-housekeeper-free"><strong>Install HouseKeeper Free</strong></a> ·
  <a href="docs/Getting-Started.md">First scan</a> ·
  <a href="SUPPORT.md">Get help</a> ·
  <a href="SECURITY.md">Report a security issue</a> ·
  <a href="https://housekeeper-mac.pages.dev/">Product site</a>
</p>

<p align="center">
  <a href="#install-housekeeper-free"><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-142524?logo=apple&amp;logoColor=white"></a>
  <a href="#install-housekeeper-free"><img alt="Apple silicon and Intel" src="https://img.shields.io/badge/Mac-Apple%20silicon%20%2B%20Intel-245854"></a>
  <a href="LICENSE"><img alt="Non-commercial source-available licence" src="https://img.shields.io/badge/Licence-Non--commercial-48655D"></a>
</p>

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

## Looking for a free CleanMyMac alternative?

HouseKeeper Free is a native macOS disk space analyser and duplicate file finder. Use it to see which folders take up space, review large files, or inspect leftovers from apps you no longer use. It is an independent tool, not affiliated with MacPaw. The public source is available for non-commercial use under the [HouseKeeper Free licence](LICENSE).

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

## Install HouseKeeper Free

**Recommended:** [Latest published Free release](https://github.com/ivnad95/HK/releases/latest). Choose `Housekeeper.dmg` from its assets and check the release notes for its build, supported architectures and signing status. HouseKeeper requires macOS 14 or later; the packaged app does not require Xcode.

**First installation:** Open the disk image, drag Housekeeper to Applications and launch it there. Download installers from the official release assets. When the release includes a SHA-256 checksum, compare it with the output of `shasum -a 256 "$HOME/Downloads/Housekeeper.dmg"` for that exact file and build. If the values differ or macOS warns that the download is damaged, stop and [get help](SUPPORT.md). Leave macOS protections enabled.

**Pinned, checksum-documented fallback: version 0.1.0, build 149.** Its release notes describe a universal Apple silicon and Intel DMG, signed with Developer ID and notarised by Apple.

**Fallback in your browser:** [Download build 149 Housekeeper.dmg](https://github.com/ivnad95/HK/releases/download/free-0.1.0-build-149/Housekeeper.dmg), then open it.

**Fallback in Terminal (build 149):** Paste the whole block and press **Return**. It downloads the same DMG to a temporary folder, checks its SHA-256 checksum and opens it only if the checksum matches.

```sh
(
  set -eu
  workdir="$(mktemp -d)"
  cd "$workdir"
  curl --fail --show-error --location --proto '=https' --proto-redir '=https' \
    --output Housekeeper.dmg \
    'https://github.com/ivnad95/HK/releases/download/free-0.1.0-build-149/Housekeeper.dmg'
  printf '%s  %s\n' '3f151242caf08cb42ed125ff06d4f883c94c9dc30a7e88bdeea412af2beee51d' Housekeeper.dmg | shasum -a 256 -c
  open Housekeeper.dmg
)
```

Drag **Housekeeper** to **Applications**, then open it from there. The Terminal command does not replace an existing installation. See the [release notes and checksum](https://github.com/ivnad95/HK/releases/tag/free-0.1.0-build-149).

## Build from source

Use this separate option only if you want to compile the app yourself. It does not install the notarised release above.

**First-time install on Mac.** You need **Xcode 26 with the macOS 26 SDK** to build. The installed app runs on **macOS 14 or later**. No paid Apple Developer membership is required.

Open **Terminal**, paste this entire block, and press **Return**. The first build can take a few minutes.

```sh
(
  set -e
  app="/Applications/Housekeeper.app"
  if [ -e "$app" ] || [ -L "$app" ]; then
    printf "HouseKeeper is already in Applications. Nothing was replaced.\n" >&2
    exit 1
  fi
  workdir="$(mktemp -d)"
  git clone https://github.com/ivnad95/HK.git "$workdir/HK"
  cd "$workdir/HK"
  ./scripts/bundle.sh
  codesign --verify --deep --strict build/Housekeeper.app
  ditto build/Housekeeper.app "$app"
  codesign --verify --deep --strict "$app"
  printf 'Installed at %s\n' "$app"
)
```

Once Terminal prints **Installed at /Applications/Housekeeper.app**, open HouseKeeper from Applications. **Installation and first launch are separate checks.** The local build has an ad-hoc signature, not an Apple Developer ID signature or notarisation. Passing `codesign --verify` checks the bundle's signature integrity; it does not mean macOS will allow the app to launch.

If macOS says **“Apple could not verify ‘Housekeeper.app’ is free of malware”**, don’t rerun the installer over the existing copy. Leave macOS protections on. To diagnose the installed copy without changing it, run:

```sh
app=/Applications/Housekeeper.app
codesign --verify --deep --strict --verbose=2 "$app"
spctl --assess --type execute --verbose=4 "$app"
```

Include those results and your macOS version in a bug report. Full Disk Access does not resolve this first-launch warning.

For setup and troubleshooting, see [Getting started](docs/Getting-Started.md). For running the test suite, see [Contributing](CONTRIBUTING.md).

## Check for Free updates

Open **Settings → Updates → Check for Updates**. If there is a newer verified Free preview, choose **View release on GitHub** to review and download it on GitHub. Free does not install a downloaded preview automatically.

Turn on update notifications in Settings if you want HouseKeeper to check periodically while it is running. macOS must also allow notifications for HouseKeeper; a new build is offered once. The app sends no analytics, and there are no email or device subscriptions.

A merge does not count as an update until its Free build passes testing and the universal preview is published. Free does not look for Pro updates.

## How cleanup stays in your hands

- **Review first.** Reclaim lists candidates before anything moves. iPhone and iPad backups, locally downloaded models and look-alike photos are left for you to review. Menu-bar Quick Clean is limited to preselected, safer categories, shows its summary first and still asks for confirmation.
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

- [Accessibility guide and keyboard shortcuts](ACCESSIBILITY.md) · [Report an accessibility issue](https://github.com/ivnad95/HK/issues/new?template=03-accessibility.yml)
- [Report a bug, suggest a feature or flag a documentation issue](https://github.com/ivnad95/HK/issues/new/choose).
- Please follow the [code of conduct](CODE_OF_CONDUCT.md) in project discussions.
- [Star the repository](https://github.com/ivnad95/HK) if Housekeeper helped you.
- [Support HouseKeeper Free with a one-off contribution](https://buy.stripe.com/9B66oI3SZ2q1bAycOHa7C00). Choose your amount at checkout. This is voluntary, does not renew, and does not include a Pro licence.
- [Ask about business sponsorship](mailto:info@hubseo.dev?subject=Sponsor%20Housekeeper). Business sponsorship is arranged separately.
- Before submitting a fix, read [CONTRIBUTING.md](CONTRIBUTING.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Forks and pull requests must stay non-commercial; mark unofficial builds as unofficial.
- For a vulnerability or exposed credential, follow the [security policy](SECURITY.md) and email [info@hubseo.dev](mailto:info@hubseo.dev) privately.

## Licence in plain words

- **You can** download, inspect, build, modify and share Housekeeper Free for personal and other non-commercial use, including publishing a fork and submitting fixes.
- **You cannot** sell it, use it inside a business, or ship it in a paid product or service without written permission. For commercial licensing, [contact us](mailto:info@hubseo.dev?subject=Housekeeper%20commercial%20licence).
- **Keep the notices.** Attribution and licence notices stay with every copy. Identify changes and mark unofficial builds and forks. The Housekeeper and HubSEO names and logos remain their owners’ trade marks.
- **Pro stays proprietary.** Housekeeper Pro and its services are outside this licence.

Read the full [Housekeeper Free Non-Commercial Source Licence](LICENSE). Earlier GPL-3.0 grants for previously distributed copies remain valid.

## Acknowledgements

HouseKeeper Free bundles [Sparkle](https://sparkle-project.org/), but does not use it to install previews automatically. Third-party components remain under their own licences; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Housekeeper and HubSEO are trade marks of their respective owners.
