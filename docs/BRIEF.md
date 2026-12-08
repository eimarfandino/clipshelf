# ClipShelf

A menu bar clipboard history for one Mac user: it works like CopyClip, and it also keeps a history of copied images.

## Replaces
CopyClip (installed in /Applications). CopyClip only keeps text; ClipShelf keeps text and images.
Why: personal tool, CopyClip lacks images. Everything else should feel the same.
Bundle id: com.efandino.clipshelf

## Main jobs
1. Silently record everything I copy (text and images) while the app runs.
2. Open the history from the menu bar and click an item to put it back on the clipboard.
3. Browse and manage history: see image thumbnails, search, delete an item, clear all, pin/keep (as CopyClip does).

## Data
- ClipItem: id, kind (text | image), createdAt, text (for text), imageFile + thumbnail + pixel size (for image), content hash (to skip duplicates), source app name.
- Images live as files in Application Support; the database only holds their paths. History is capped by item count and total image size, oldest deleted first.

## Shape
Menu bar extra (no Dock icon) with a history popover/menu, a Settings window (history size, launch at login, ignored apps), macOS 26 or later.
Local data. Works offline. No accounts.

## System hooks
Menu bar item, pasteboard polling (NSPasteboard.changeCount), optional global shortcut to open history (as CopyClip). Skip copies marked concealed or transient (org.nspasteboard.ConcealedType, org.nspasteboard.TransientType, com.agilebits.onepassword), so password managers never land in history.

## Reference
CopyClip. Needs a side-by-side feature walk-through (the `clone` skill) before the stories are final.

## Look
Native, system accent color, decided by the agent.

## Done means
- Feature check against CopyClip passes side by side.
- Image round-trip: copy a screenshot, see it in history, click it, paste it back intact.
- History, images included, survives quit and relaunch.
- Password-manager copies are not recorded.

## Sync (added)
Optional, off by default: clips are shared as small files in iCloud Drive/ClipShelf (no paid developer account needed; CloudKit was ruled out because the Apple ID is free). Newest change wins, deletions travel as markers, history limits stay per Mac.

## Screenshot shortcut (added)
⌘⇧2 (any app) drags a screen area into the clipboard, like ⌘⇧4 without the Desktop file, using macOS's `screencapture -i -c`. The clipboard monitor then records it as an image. Toggle in Settings > General > Screenshots; also in the menu. First use asks for Screen Recording permission.

## Not in version one
- Auto-paste into other apps (needs Accessibility permission).
- Rich text, file and other pasteboard types beyond plain text and images.
