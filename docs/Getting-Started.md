# Getting started with HouseKeeper Free

HouseKeeper Free is a native macOS cleaner. It shows what it finds before you choose what to move to Trash. You can restore supported moves while the files are still in Trash.

[Visit HouseKeeper](https://housekeeper-mac.pages.dev/) · [Source and README](https://github.com/ivnad95/HK) · [Releases](https://github.com/ivnad95/HK/releases) · [Discussions](https://github.com/ivnad95/HK/discussions)

## Get started

**Build from source (recommended).** You need Xcode 26 and the macOS 26 SDK. The resulting application targets macOS 14 or later. You do not need paid Apple Developer Program membership to build it locally.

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

**Try the universal DMG preview.** The [Free prerelease](https://github.com/ivnad95/HK/releases/tag/free-preview-0a1a8fc) contains a DMG for Intel and Apple silicon, plus a SHA-256 checksum. It is ad-hoc signed and not notarised, so macOS may refuse to open it. If it does, use the source build. Do not disable Gatekeeper.

## Your first clean

1. Start with **System Overview** or **Reclaim** and let the scan build a list of candidates. Scanning reads your selected locations; it does not remove files.
2. Review each candidate. Leave backups, personal folders, and anything you do not recognise unselected.
3. Confirm only the items you want to move to Trash. Use **History** to restore supported moves before the Trash is emptied.

Full Disk Access is optional. Without it, protected locations can be skipped. Emptying the Trash is a separate, permanent action; check its contents first.

## Report a problem or contribute

- [Open an issue](https://github.com/ivnad95/HK/issues/new) with your macOS version, Intel or Apple silicon, the app build or source commit, and the steps to reproduce. Remove private paths, account information, and licence keys from screenshots and logs.
- [Read the contribution guide](https://github.com/ivnad95/HK/blob/main/CONTRIBUTING.md) before opening a pull request.
- Run `swift test --no-parallel` before submitting code. Some tests move disposable fixtures through the system Trash; use a disposable macOS account or VM if necessary.
- For a security issue or an accidentally exposed credential, email [info@hubseo.dev](mailto:info@hubseo.dev) privately rather than opening a public issue.

## Free, Pro and support

The public repository contains the **Free edition** under the [non-commercial source-available licence](https://github.com/ivnad95/HK/blob/main/LICENSE). HouseKeeper Pro is separate and proprietary; its source and licence services are not included here.

For Pro or licence help, use the [HouseKeeper Pro page](https://housekeeper-mac.pages.dev/#pro). To [sponsor or support HouseKeeper](https://housekeeper-mac.pages.dev/#support-project), use the options on the official site.
