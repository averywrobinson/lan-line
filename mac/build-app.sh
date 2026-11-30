#!/bin/bash
# Build Lan-Line.app (release), sign it, install to ~/Applications/Lan-Line.app.
# Signs with the "Lan-Line Dev" identity if it exists (keeps the firewall allow across rebuilds), else ad-hoc.
# SIGN_ID="Developer ID Application: …" (set by package.sh for release builds) signs with that identity instead,
# with the hardened runtime and a secure timestamp, as notarization requires.
set -euo pipefail
cd "$(dirname "$0")"
# Universal binary: Apple Silicon (arm64) and Intel (x86_64) in one app.
ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}" -Xswiftc -warnings-as-errors 2>&1 | tail -3
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/LanLine"
case "$(lipo -archs "$BIN")" in *arm64*x86_64*|*x86_64*arm64*) ;; *) echo "not universal: $(lipo -archs "$BIN")"; exit 1 ;; esac
APP=".build/Lan-Line.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lan-Line"
# Drop debug symbols: their debug map names this machine's build folders (home folder path).
strip -S -x "$APP/Contents/MacOS/Lan-Line"
if LC_ALL=C grep -a -q "$HOME" "$APP/Contents/MacOS/Lan-Line"; then echo "binary still contains $HOME"; exit 1; fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The arrival sounds you can pick in Settings (beta.12), so a notification banner plays the same one.
"$APP/Contents/MacOS/Lan-Line" --write-sounds "$APP/Contents/Resources"
ls "$APP/Contents/Resources"/lanline-*.wav >/dev/null
FULL="$(cat ../VERSION)"                       # e.g. 0.9.0-beta.1
VERSION="${FULL%%-*}"                          # 0.9.0
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 0)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.avery.lan-line</string>
  <key>CFBundleName</key><string>Lan-Line</string>
  <key>CFBundleDisplayName</key><string>Lan-Line</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHumanReadableCopyright</key><string>Lan-Line ${FULL}. Drop here. Grab there. MIT License.</string>
  <key>CFBundleExecutable</key><string>Lan-Line</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LanLineVersion</key><string>${FULL}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <!-- beta.10: files dropped on the Dock icon (and Finder's Open With → Lan-Line) are sent. "Alternate": never the default app. -->
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Anything to send</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.item</string><string>public.folder</string></array>
  </dict></array>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>com.avery.lan-line.stage</string>
    <key>CFBundleURLSchemes</key><array><string>lanline</string></array>
  </dict></array>
</dict></plist>
PLIST
# The Share extension (Finder → Share → Lan-Line), signed before the app that contains it.
if [ -n "${SIGN_ID:-}" ]; then
  ID="$SIGN_ID"; SIGN_OPTS=(--options runtime --timestamp)
elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"Lan-Line Dev"'; then
  ID="Lan-Line Dev"; SIGN_OPTS=()
else
  ID="-"; SIGN_OPTS=()
fi
SIGN_ID="$ID" ShareExtension/build-appex.sh "$PWD/$APP" "$FULL" "$BUILD"
codesign --force --sign "$ID" "${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"}" --identifier com.avery.lan-line "$APP"
codesign --verify --strict "$APP"
[ "${1:-}" = "--no-install" ] && { echo "built $APP ($FULL)"; exit 0; }
mkdir -p "$HOME/Applications"
# ditto overwrites in place, so the existing install is replaced without deleting it first
ditto "$APP" "$HOME/Applications/Lan-Line.app"
echo "installed $HOME/Applications/Lan-Line.app ($FULL build $BUILD, signed: $ID)"
