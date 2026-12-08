#!/bin/zsh
# Builds ClipShelf and packs it into dist/ClipShelf-<version>.dmg
# (the app plus an Applications shortcut, so people drag it across).
#
# The app is signed with your Apple Development certificate (or ad hoc), not
# notarized. On another Mac, macOS blocks the first open: right-click the app,
# choose Open, or run:  xattr -dr com.apple.quarantine /Applications/ClipShelf.app
set -euo pipefail
here=${0:A:h:h}
name="ClipShelf"

"$here/build.sh"
app="$HOME/Applications/$name.app"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
dmg="$here/dist/$name-$version.dmg"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"

mkdir -p "$here/dist"
rm -f "$dmg"
hdiutil create -volname "$name" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
echo "built $dmg ($(du -h "$dmg" | cut -f1))"
shasum -a 256 "$dmg"
