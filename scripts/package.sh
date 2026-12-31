#!/bin/bash
# Builds "Keyboard Fingerprint.app" for Apple and Intel Macs and packs it into dist/KeyboardFingerprint.dmg.
#   scripts/package.sh [version]
#   scripts/package.sh --here [version]     only the app, only for this Mac's chip (what you want when installing from source)
# Works with Xcode or Apple's Command Line Tools. Signs with a "Developer ID Application" certificate if there is one,
# else with "Apple Development", else without an identity (then the background service stays off). To let Apple check it too, store the login once and pass its name:
#   xcrun notarytool store-credentials kf-notary
#   KF_NOTARY=kf-notary scripts/package.sh 1.0
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun --find swift >/dev/null 2>&1 || { echo "Apple's developer tools are missing. Install them with: xcode-select --install"; exit 1; }
HERE=0; ARCHS="arm64 x86_64"
if [ "${1:-}" = "--here" ]; then HERE=1; ARCHS="$(uname -m)"; shift; fi
VERSION="${1:-0.1.0}"; BUILD="$(date +%Y%m%d%H%M)"
NAME="Keyboard Fingerprint"; APP="dist/$NAME.app"; DMG="dist/KeyboardFingerprint.dmg"

grep -qi buffalo models/models.kfm && { echo "models.kfm mentions Buffalo: it must not ship"; exit 1; }

echo "Building..."
for a in $ARCHS; do
  swift build -c release --arch $a --scratch-path ".build/release-$a" --product KeyboardFingerprint >&2
  swift build -c release --arch $a --scratch-path ".build/release-$a" --product KFGuard >&2
done
rm -rf dist/stage "$APP" "$DMG"; mkdir -p "$APP/Contents/"{MacOS,Resources,Library/LaunchDaemons,Library/LaunchAgents}
for p in KeyboardFingerprint KFGuard; do
  PARTS=(); for a in $ARCHS; do PARTS+=(".build/release-$a/$a-apple-macosx/release/$p"); done
  lipo -create "${PARTS[@]}" -output "$APP/Contents/MacOS/$p"
  strip -Sx "$APP/Contents/MacOS/$p"
done
sed -e "s/VERSION/$VERSION/" -e "s/BUILD/$BUILD/" packaging/Info.plist > "$APP/Contents/Info.plist"
cp packaging/app.keyboardfingerprint.guard.plist "$APP/Contents/Library/LaunchDaemons/"
cp packaging/app.keyboardfingerprint.watcher.plist "$APP/Contents/Library/LaunchAgents/"
cp models/models.kfm "$APP/Contents/Resources/"
cp DATA.md "$APP/Contents/Resources/Data sources.md"

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; mkdir "$T/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s packaging/icon.png --out "$T/AppIcon.iconset/icon_${s}x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) packaging/icon.png --out "$T/AppIcon.iconset/icon_${s}x$s@2x.png" >/dev/null
done
iconutil -c icns "$T/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"

IDS="$(security find-identity -v -p codesigning)"
ID="$(echo "$IDS" | awk '/Developer ID Application/{print $2; exit}')"; STAMP=--timestamp; KIND="Developer ID"
if [ -z "$ID" ]; then ID="$(echo "$IDS" | awk '/Apple Development/{print $2; exit}')"; STAMP=--timestamp=none; KIND="Apple Development (test only)"; fi
if [ -z "$ID" ]; then ID=-; KIND="no identity (background service stays off)"; fi
echo "Signing: $KIND"
codesign --force --options runtime $STAMP -s "$ID" -i app.keyboardfingerprint.guard "$APP/Contents/MacOS/KFGuard"
codesign --force --options runtime $STAMP -s "$ID" "$APP"
codesign --verify --deep --strict "$APP"

if [ $HERE = 1 ]; then echo "Done: $APP"; exit 0; fi

mkdir "$T/dmg"; ditto "$APP" "$T/dmg/$NAME.app"; ln -s /Applications "$T/dmg/Applications"
hdiutil create -quiet -volname "$NAME" -srcfolder "$T/dmg" -fs HFS+ -format UDZO -ov "$DMG"
codesign $STAMP -s "$ID" "$DMG"
if [ -n "${KF_NOTARY:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$KF_NOTARY" --wait
  xcrun stapler staple "$DMG"
else echo "Not checked by Apple (no KF_NOTARY): other Macs will warn before opening it"; fi
if [ -d site ]; then cp "$DMG" site/; fi
ls -lh "$DMG" | awk '{print $5, $9}'; shasum -a 256 "$DMG"
