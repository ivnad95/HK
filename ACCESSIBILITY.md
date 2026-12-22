# Accessibility in Housekeeper Free

Housekeeper Free aims to make it possible to scan a Mac, review individual files, cancel an action and find recovery options using a keyboard or assistive technology. If a control gets in your way, [report an accessibility issue](https://github.com/ivnad95/HK/issues/new?template=03-accessibility.yml) or [email the maintainers](mailto:info@hubseo.dev?subject=Housekeeper%20Free%20accessibility).

## Keyboard and display options

- **Open the command palette.** Press **Command + K** or choose **Go → Command Palette**. The Go menu also lists the keyboard shortcuts for switching sections.
- **Keep navigation visible.** If the dock hides automatically, choose **Go → Pin Dock Always Visible**. **Control + Command + S** switches between pinned and auto-hide modes.
- **Reduce movement.** In Housekeeper, open **Settings → General → Reduce motion**. This reduces transitions. Scanning and progress indicators can still animate.
- **Check whether Undo is available.** Look in the **Edit** menu for the command to undo a move to the Bin. When the current screen offers that action, press **Command + Z**. Recovery depends on the files still being in the Bin and the move history being available.

For VoiceOver, Zoom, contrast and keyboard options, open **Apple menu → System Settings → Accessibility**. See [Apple’s guide to Mac accessibility settings](https://support.apple.com/en-gb/guide/mac-help/mchlp1400/mac).

## Tell us about a barrier

The [accessibility issue form](https://github.com/ivnad95/HK/issues/new?template=03-accessibility.yml) is public. If the form is difficult to use or you prefer a private conversation, email [info@hubseo.dev](mailto:info@hubseo.dev?subject=Housekeeper%20Free%20accessibility). You can send a short text description. No GitHub account, screenshot, recording or medical information is needed to report by email.

Tell us which task you were trying to complete, where you got stuck and what you expected instead. If convenient, include the app and macOS versions and any relevant settings. For example, “When I close the file details panel, keyboard focus goes back to the top of the list. I expected to return to the file I selected.”

Please remove personal file names, paths and account details from anything you share. If you cannot tell which files an action will affect, cancel it. You do not need to move or delete anything to demonstrate a problem. For suspected unsafe file access or exposure of private data, follow the [security policy](SECURITY.md).

## Accessibility checks for contributors

Use disposable test files and check the part of the app you changed. Record what you tested, the result and any checks you could not complete in the pull request.

- **Keyboard.** Complete the task without a pointer. Check that focus is visible, follows a useful order and returns to the right control after closing a sheet. Make sure every confirmation offers a reachable way to cancel.
- **VoiceOver.** Check control names, roles, values and selection states. In file review, verify that a user can identify the selected items, the proposed action and any warning before confirming.
- **Visual information.** Provide text for important chart values and status changes. Pair colours and icons with meaningful labels. Check that warnings and action buttons stay readable with increased contrast, reduced transparency and a narrow window.
- **Motion.** Try the task with Reduce Motion enabled. Check that the outcome remains clear if a transition is skipped.
- **Documentation.** Use descriptive links, meaningful alternative text and written steps for instructions shown in images or recordings.

These are review goals. Coverage can vary by build and screen. A report about a barrier is welcome even if the task works elsewhere in the app.
