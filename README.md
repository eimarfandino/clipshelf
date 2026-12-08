# ClipShelf

A clipboard history for the Mac menu bar that keeps **images as well as text**.

Click the menu bar icon, pick an earlier copy, and it goes back on your clipboard. Text is kept, and so are screenshots and copied pictures, with a thumbnail in the menu.

It is a personal tool, written in native Swift and SwiftUI. Everything stays on your Mac unless you turn on iCloud Drive sync.

## Features

- **Text and image history.** Copy a screenshot, see it in the menu, click it, paste it back intact. Images are stored as PNG files, with a small thumbnail for the list.
- **A familiar menu.** One line per clip, pinned clips first, and ⌘0 to ⌘9 for the first ten. Also: Show History Window, Pause Recording, Delete All History, Preferences.
- **History window.** Search, filter by All / Text / Images / Pinned, pin clips you want to keep.
- **Screenshot to clipboard with ⌘⇧2.** Drag a rectangle on screen in any app. The picture goes to the clipboard and into your history, with no file on the Desktop. Space picks a window, Escape cancels.
- **Passwords are never recorded.** Copies marked as concealed or transient (1Password and other password managers use these markers) are skipped. You can also ignore whole apps in Settings > Ignored Apps.
- **Limits you set.** How many clips to remember (default 200), how many the menu shows (20), characters per clip (40), and an image storage limit (500 MB). The oldest unpinned clips go first.
- **Survives restart.** History lives in a local SwiftData database.
- **Optional iCloud Drive sync** between your Macs (off by default, details below).
- **Start at login** and **Record clipboard history** switches in Settings > General.

## Requirements

- macOS 26 or later
- Xcode 26 or later (for the Swift 6.2 toolchain). There is no Xcode project: ClipShelf is a Swift package.

## Download

Get the latest `ClipShelf-<version>.dmg` from the [Releases page](https://github.com/eimarfandino/clipshelf/releases/latest). It needs a Mac with Apple silicon running macOS 26 or later.

1. Open the DMG and drag ClipShelf to Applications.
2. Open it. The app is not notarized by Apple, so macOS blocks the first launch of a downloaded copy. Right-click ClipShelf and choose Open, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/ClipShelf.app
   ```

3. Look for the paperclip in the menu bar. ClipShelf has no Dock icon.

To check the download, compare its checksum with the `.sha256` file on the same release:

```bash
shasum -a 256 ~/Downloads/ClipShelf-<version>.dmg
```

Release builds are made by GitHub Actions and signed ad hoc, so macOS may ask for the Screen Recording permission again after each update. There is no automatic updater: download the new DMG and replace the app. See [Releases](#releases) for how versions are chosen.

## Build and install

```bash
git clone git@github.com:eimarfandino/clipshelf.git
cd clipshelf
./build.sh --open
```

`build.sh` builds a release binary, wraps it in `ClipShelf.app`, signs it, installs it to `~/Applications/ClipShelf.app`, and (with `--open`) restarts the app. Build output goes to `~/Library/Developer/ClipShelf`, outside the repo.

To make the disk image yourself, run `tools/make-dmg.sh`. It builds the app and writes `dist/ClipShelf-<version>.dmg`. Set `VERSION=1.2.3` to stamp a version.

**Signing.** The script signs with the first "Apple Development" certificate in your keychain (a free Apple ID works: Xcode > Settings > Accounts > Manage Certificates), and falls back to ad hoc signing. Use a certificate if you can: macOS stores permissions per signature, and ad hoc builds ask again after every rebuild. Set `SIGN_IDENTITY` to pick a specific one.

ClipShelf is a menu bar app with no Dock icon. Look for the paperclip in the menu bar.

## Permissions

- **Screen Recording**: macOS may ask the first time you use ⌘⇧2, because the screenshot is taken by its own `screencapture` tool on ClipShelf's behalf. Nothing else needs a permission.
- **iCloud Drive access**: macOS may ask once when you switch on sync.

## iCloud Drive sync

Turn it on in Settings > General > Sync. No paid developer account or CloudKit is involved. ClipShelf writes small files into `iCloud Drive/ClipShelf` and the other Mac reads them:

- one JSON file per clip, plus the PNG for image clips
- the newest change wins; deleting a clip deletes it on every Mac (a short-lived marker travels with it)
- history limits and trimming stay per Mac: a Mac with a small limit does not delete clips from the others

Anyone who can open that iCloud folder can read your clips, so leave sync off if that matters. Passwords and other concealed copies are never recorded, so they never reach it.

## Where the data lives

```
~/Library/Application Support/ClipShelf/
  ClipShelf.store        SwiftData database (text, thumbnails, metadata)
  Images/                full-size PNG files
```

## Project layout

```
Sources/ClipShelfKit/    rules with no UI: privacy filter, trimming, text helpers, sync rules
Sources/ClipShelf/       the app: menu, history window, settings, clipboard monitor, sync engine
Tests/                   unit tests for ClipShelfKit
tools/                   self-test, snapshot, and layout-check scripts
docs/BRIEF.md            what the app is for and what it leaves out
```

How it works in short: a timer checks the pasteboard's change counter twice a second. When it changes, ClipShelf skips private copies, then records the text (or the image, if the copy holds only an image), and removes duplicates by content fingerprint so a repeated copy moves to the top instead of piling up.

## Development

```bash
swift test --scratch-path ~/Library/Developer/ClipShelf/test-build   # unit tests
tools/selftest.sh                                                    # the app's real functions on a temp store, including a two-Mac sync run
tools/snap.sh                                                        # light and dark screenshots into /tmp/ClipShelf-shots
tools/grid-lint.sh                                                   # spacing numbers must sit on the 4 pt grid
```

The self-test, snapshots, and seed data only run against a private store in `/tmp` (`APP_STORE`), a private pasteboard, and never touch your real history or clipboard. See `CLAUDE.md` for the full set of project rules.

## Releases

Releases are automatic. Every push to `main` runs the tests and, when the commits call for it, publishes a new DMG on the Releases page. The version comes from [Conventional Commits](https://www.conventionalcommits.org) since the last release:

| Commit | Release |
| --- | --- |
| `feat: ...` | minor (0.2.0 → 0.3.0) |
| `fix: ...`, `perf: ...` | patch (0.2.0 → 0.2.1) |
| `feat!: ...` or a `BREAKING CHANGE:` line | major (0.2.0 → 1.0.0) |
| `docs:`, `chore:`, `ci:`, `refactor:`, `test:` | no release |

The workflow is `.github/workflows/release.yml`; the version rules are in `tools/next-version.sh` and tested by `tools/test-next-version.sh`. The version is stored as a git tag (`v1.2.3`), not in a file, and the release notes list the commits.

## Not included

Auto-paste into other apps (it needs Accessibility permission), rich text and files (only plain text and images are kept), and any server or account.
