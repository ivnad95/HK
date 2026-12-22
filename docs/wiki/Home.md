<p align="center">
  <img src="https://raw.githubusercontent.com/ivnad95/HK/main/docs/screens/housekeeper-logo-transparent.png" width="86" alt="">
</p>

<h1 align="center">Housekeeper Free</h1>

<p align="center">
  Find out what’s taking up space on your Mac, review the files and decide what to keep.
</p>

<p align="center">
  <a href="https://github.com/ivnad95/HK/releases/latest"><strong>Download Free</strong></a> ·
  <a href="https://github.com/ivnad95/HK/blob/main/ACCESSIBILITY.md">Accessibility</a> ·
  <a href="https://github.com/ivnad95/HK/discussions">Ask a question</a> ·
  <a href="https://github.com/ivnad95/HK/issues/new/choose">Report a problem</a>
</p>

**New here?** Start with [installation](#install-housekeeper-free) and [your first scan](#run-your-first-scan). If you moved something by mistake, **leave the Bin intact** and go straight to [recovery](#restore-a-file).

## Choose the right tool

| I want to… | Open | What to look for |
| --- | --- | --- |
| Get an overview | **System Overview** | A guided first scan and a summary of findings. |
| Find a folder that is using a lot of space | **Storage Atlas** | Explore the largest folders and inspect their contents. |
| Review caches and logs | **Reclaim** | Check which app owns each item and why it was suggested. |
| Find duplicate or old files | **File Explorer** | Compare locations and choose which copy to keep. Similar photos can be different shots. |
| Remove an app | **App Manager** | Inspect the app and its associated files before confirming. |
| Review what runs at login | **Resource Monitor** | Review login items and background processes. |
| Check privacy settings | **Privacy & Integrity** | Review permissions and privacy traces. |
| Put something back | **Recovery Centre** | Find a recent move in History and check whether Undo is available. |

## Install Housekeeper Free

1. Check **Apple menu → About This Mac**. Housekeeper Free requires macOS 14 or later. Check the release notes for support for your Mac’s processor.
2. Open the [latest Free release](https://github.com/ivnad95/HK/releases/latest). Under **Assets**, download **Housekeeper.dmg**. The source archives are for developers.
3. Open the disk image, drag **Housekeeper** to **Applications** and eject the disk image.
4. Open **Housekeeper** from **Applications**. You can use Free without an account, a subscription or Xcode.

To update, open **Settings → Updates → Check for Updates**. If a newer Free preview is offered, choose **View release on GitHub** and review its notes before installing it.

## Run your first scan

1. Open **Reclaim** and start a scan. You can inspect the results without moving any files.
2. Expand a category. Check the file names, locations and explanations. Leave anything you do not recognise unselected.
3. Review the selected items and their total. If you only wanted to see where space went, you can stop here.
4. Confirm the move to the **Bin** only when the selection looks right. Check the summary for items that moved, were skipped or failed.

For example, if a large folder appears in Storage Atlas, open it to see what it contains. A folder of original videos may be worth keeping. A cache may be replaceable, but its app may need to rebuild it or download it again.

> **Moved to the Bin and space freed are different measurements.** Files in the Bin still occupy storage. Emptying the Bin permanently removes its contents, including items put there outside Housekeeper. Check the whole Bin first.

## Restore a file

If the result screen still offers **Undo**, use it to put back the supported items from that move. Otherwise open **Recovery Centre**, find the relevant entry in **History** and check the available recovery actions.

Recovery depends on the item still being in the Bin, its history being available and the original location being accessible. If Undo is unavailable, open the Bin in Finder and look for the item. If Finder offers **Put Back**, you can restore it there. If the Bin was emptied, check your backups.

## Troubleshooting

**Why did a scan skip some folders?** Full Disk Access is optional. Without it, some locations may be unreadable. If you choose to grant access, check **System Settings → Privacy & Security → Full Disk Access** for the copy in Applications. Quit and reopen Housekeeper, then use **Settings → General → Full Disk Access → Check Again**.

**Why won’t the app open?** Check whether the warning appeared when you opened the disk image or launched the installed app. Compare the download with the checks listed in its [release notes](https://github.com/ivnad95/HK/releases). Keep macOS protections enabled. Full Disk Access does not resolve a launch warning. See the [installation troubleshooting guide](https://github.com/ivnad95/HK/blob/main/docs/Getting-Started.md).

**How can I navigate without a pointer?** Press **Command + K** to open the command palette. The **Go** menu lists shortcuts. **Settings → General → Reduce motion** reduces transitions. See [keyboard and accessibility guidance](https://github.com/ivnad95/HK/blob/main/ACCESSIBILITY.md).

**Do my files leave my Mac?** Free scans run locally. The app may keep file hashes in its own data folder. Free does not upload scan results or send telemetry. Update checks use the network.

## Free and Pro

Free includes the tools listed above. [Housekeeper Pro](https://housekeeper-mac.pages.dev/#pro) is a separate, optional app with storage history, planning, alerts and automation. The product page lists current pricing and availability. For an existing purchase, use [licence and billing support](https://housekeeper-mac.pages.dev/#pro-licence). Keep licence keys and receipts out of public reports.

## Get help or contribute

- **Questions** — [Ask the community](https://github.com/ivnad95/HK/discussions). For general help by email, contact [info@hubseo.dev](mailto:info@hubseo.dev).
- **Public feedback** — [Report a bug](https://github.com/ivnad95/HK/issues/new?template=01-bug.yml), [suggest a feature](https://github.com/ivnad95/HK/issues/new?template=02-feature.yml), [flag an accessibility barrier](https://github.com/ivnad95/HK/issues/new?template=03-accessibility.yml) or [correct the documentation](https://github.com/ivnad95/HK/issues/new?template=04-docs.yml). Remove personal paths and account details from screenshots.
- **Security or unexpected file access** — Stop the affected action and follow the [private reporting instructions](https://github.com/ivnad95/HK/blob/main/SECURITY.md). You do not need to repeat a potentially harmful operation.
- **Contributions** — Read the [contribution guide](https://github.com/ivnad95/HK/blob/main/CONTRIBUTING.md), [code of conduct](https://github.com/ivnad95/HK/blob/main/CODE_OF_CONDUCT.md) and [non-commercial source licence](https://github.com/ivnad95/HK/blob/main/LICENSE). Developers can also [build Free from source](https://github.com/ivnad95/HK#build-from-source).
