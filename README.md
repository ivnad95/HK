# HouseKeeper Free

**Find what is filling your Mac and review each item before moving it to the Trash.**

[![Download](https://img.shields.io/badge/Download-macOS-2563eb)](https://housekeeper-mac.pages.dev/)
[![Explore Pro](https://img.shields.io/badge/Explore-HouseKeeper_Pro-5366a5)](https://housekeeper-mac.pages.dev/#pro)
[![Sponsor](https://img.shields.io/badge/Ask_about-Sponsorship-c53e86)](mailto:info@hubseo.dev?subject=HouseKeeper%20sponsorship)
[![Donate](https://img.shields.io/badge/Ask_about-a_one--off_donation-18796b)](mailto:info@hubseo.dev?subject=HouseKeeper%20donation)

![HouseKeeper Smart Care scan](https://housekeeper-mac.pages.dev/images/product/smart-care-1200.webp)

| Free features | What you can do |
| --- | --- |
| Smart Care | Scan for clutter and review the results before cleaning. |
| My Clutter | Find duplicates, similar photos, and large or old files. |
| Applications | Review installed apps and their leftovers. |
| Space Lens | See how folders and files use your storage. |
| Trash and Undo | Restore recorded moves while the files and their history are available. |

![HouseKeeper Space Lens storage view](https://housekeeper-mac.pages.dev/images/product/space-lens-1200.webp)

## Install on macOS

Use [the official download page](https://housekeeper-mac.pages.dev/) to check compatibility for the current disk image. HouseKeeper requires macOS 14 or later. Choose **Apple menu → About This Mac** to identify your chip.

Open the downloaded DMG, drag HouseKeeper into Applications and eject the disk image. You can also download and open the same image in Terminal:

```sh
dmg="$HOME/Downloads/Housekeeper.dmg"
curl --fail --location --proto '=https' --proto-redir '=https' \
  --output "$dmg" https://housekeeper-mac.pages.dev/Housekeeper.dmg &&
  open "$dmg"
```

If macOS blocks the official download on first open, review the warning in **System Settings → Privacy & Security** before deciding whether to approve it.

## Build and contribute

Build on a Mac with Xcode 26 and the macOS 26 SDK. The compiled app runs on macOS 14 or later. Run `swift test` to run the suite, or `swift build -c release` to compile the package. See [the contribution guide](CONTRIBUTING.md) before submitting a pull request.

## HouseKeeper Pro

Pro adds Time Lens storage history, Watchdog alerts, preview-first Automation, Space Plan and Waste Map. Explore the [Pro features and trial](https://housekeeper-mac.pages.dev/#pro).

![HouseKeeper Pro Studio](https://housekeeper-mac.pages.dev/images/product/pro-studio-1200.webp)

## Licence

HouseKeeper Free is source-available for non-commercial use. The [Free licence](LICENSE) sets out how you may build, modify and share it. Commercial permissions and support enquiries go to **info@hubseo.dev**.
