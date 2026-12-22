# Getting started with HouseKeeper Free

HouseKeeper Free is a native macOS cleaner. It shows what it finds before you choose what to move to Trash. You can restore supported moves while the files are still in Trash.

[Visit HouseKeeper](https://housekeeper-mac.pages.dev/) · [Source and README](https://github.com/ivnad95/HK) · [Releases](https://github.com/ivnad95/HK/releases) · [Discussions](https://github.com/ivnad95/HK/discussions)

## Get started

**Install the signed app.** [Download Housekeeper.dmg](https://github.com/ivnad95/HK/releases/download/free-0.1.0-build-172/Housekeeper.dmg), open it and drag Housekeeper into Applications. If you downloaded the withdrawn build 1028 ZIP, discard it and replace its extracted app with this signed copy.

## Your first clean

1. Start with **System Overview** or **Reclaim** and let the scan build a list of candidates. Scanning reads your selected locations; it does not remove files.
2. Review each candidate. Leave backups, personal folders, and anything you do not recognise unselected.
3. Confirm only the items you want to move to Trash. Use **History** to restore supported moves before the Trash is emptied.

Full Disk Access is optional. Without it, protected locations can be skipped. Emptying the Trash is a separate, permanent action; check its contents first.

## If installation or Full Disk Access is blocked

- **macOS says it could not verify HouseKeeper.** Keep Gatekeeper enabled. Build 172 has a stapled notarisation ticket. If the warning persists with that download, follow the [read-only checks](../README.md#build-from-source) and [contact support](../SUPPORT.md). Full Disk Access does not change this check.
- **The DMG itself won’t open or macOS calls the app damaged:** Note the exact error and whether it occurred opening the DMG or launching the copied app. Compare the downloaded DMG’s SHA-256 with the file on its GitHub release before assuming the download is intact.
- **HouseKeeper isn't in Applications after running the Terminal block:** The block stops at the first error. Check the first error above the final prompt. The app should be at `/Applications/Housekeeper.app` only after the build and signature check succeed.
- **Full Disk Access is on but HouseKeeper still shows it as off:** Quit HouseKeeper with **⌘Q**. In **System Settings → Privacy & Security → Full Disk Access**, make sure the enabled entry is the copy in **Applications**, not a copy in Downloads, a mounted DMG or a development build. Reopen the app from **Applications**, then go to **HouseKeeper → Settings → General → Full Disk Access → Check Again**. If the status still disagrees, expand **What was checked** and note the results. You can keep using Free features that don't require access to protected locations. See [Apple's Full Disk Access guidance](https://support.apple.com/guide/mac-help/mchl211c911f/mac).

## Report a problem or contribute

- [Open an issue](https://github.com/ivnad95/HK/issues/new) with your macOS version, Intel or Apple silicon, the app build or source commit, and the steps to reproduce. Remove private paths, account information, and licence keys from screenshots and logs.
- [Read the contribution guide](https://github.com/ivnad95/HK/blob/main/CONTRIBUTING.md) before opening a pull request.
- Run `swift test --no-parallel` before submitting code. Some tests move disposable fixtures through the system Trash; use a disposable macOS account or VM if necessary.
- For a security issue or an accidentally exposed credential, email [info@hubseo.dev](mailto:info@hubseo.dev) privately rather than opening a public issue.

## Free, Pro and support

The public repository contains the **Free edition** under the [non-commercial source-available licence](https://github.com/ivnad95/HK/blob/main/LICENSE). HouseKeeper Pro is separate and proprietary; its source and licence services are not included here.

For Pro or licence help, use the [HouseKeeper Pro page](https://housekeeper-mac.pages.dev/#pro). To [sponsor or support HouseKeeper](https://housekeeper-mac.pages.dev/#support-project), use the options on the official site.
