#!/bin/sh
# ./build.sh            — release-сборка build/XPanel.app
# ./build.sh --profile  — та же сборка с правом get-task-allow в build/XPanel-Profile.app:
#                         Instruments (SwiftUI, Animation Hitches) может подключиться к процессу.
#                         Только для профилирования: право разрешает другим процессам отлаживать приложение.
set -e
cd "$(dirname "$0")"
PROFILE=0
UNIVERSAL=0
case "${1:-}" in
  --profile) PROFILE=1 ;;
  --universal) UNIVERSAL=1 ;;
  "") ;;
  *) echo "Usage: $0 [--profile|--universal]" >&2; exit 1 ;;
esac

if [ ! -f AppIcon.icns ] || [ Tools/make_icon.swift -nt AppIcon.icns ]; then
  echo "Рисую иконку…"
  TMP=$(mktemp -d)
  swift Tools/make_icon.swift "$TMP/icon.png"
  SET="$TMP/AppIcon.iconset"; mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$TMP/icon.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
    d=$((s*2)); sips -z $d $d "$TMP/icon.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o AppIcon.icns
  cp "$TMP/icon.png" AppIcon.png
  rm -rf "$TMP"
fi

set --
[ "$UNIVERSAL" = 0 ] || set -- --arch arm64 --arch x86_64
swift build -c release --product XPanel "$@"
BIN=$(swift build -c release --product XPanel --show-bin-path "$@")
BUILD_DIR="${XPANEL_BUILD_DIR:-build}"
APP="$BUILD_DIR/XPanel.app"
[ "$PROFILE" = 1 ] && APP="$BUILD_DIR/XPanel-Profile.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/XPanel" "$APP/Contents/MacOS/XPanel"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/ru.lproj Resources/en.lproj "$APP/Contents/Resources/"
xcrun xcstringstool compile Resources/Localizable.xcstrings -o "$APP/Contents/Resources" >/dev/null
SPARKLE=.build/artifacts/sparkle/Sparkle
FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$FRAMEWORK"
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
cp LICENSE "$APP/Contents/Resources/XPanel-LICENSE.txt"
./Tools/scanwatch/build.sh "$APP/Contents/Resources/scanwatch"

PLIST="$APP/Contents/Info.plist"
if [ -n "${XPANEL_RELEASE_VERSION:-}" ]; then
  : "${XPANEL_UPDATE_FEED_URL:?}" "${XPANEL_SPARKLE_PUBLIC_KEY:?}"
  plutil -replace CFBundleShortVersionString -string "$XPANEL_RELEASE_VERSION" "$PLIST"
  plutil -replace CFBundleVersion -string "$XPANEL_RELEASE_VERSION" "$PLIST"
  plutil -insert SUFeedURL -string "$XPANEL_UPDATE_FEED_URL" "$PLIST"
  plutil -insert SUPublicEDKey -string "$XPANEL_SPARKLE_PUBLIC_KEY" "$PLIST"
  plutil -insert SUEnableAutomaticChecks -bool YES "$PLIST"
  plutil -insert SUAllowsAutomaticUpdates -bool NO "$PLIST"
  plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$PLIST"
  plutil -insert SURequireSignedFeed -bool YES "$PLIST"
fi

if [ -n "${XPANEL_SIGN_IDENTITY:-}" ]; then
  : "${XPANEL_SIGN_KEYCHAIN:?}"
  set -- --options runtime --timestamp --keychain "$XPANEL_SIGN_KEYCHAIN" --sign "$XPANEL_SIGN_IDENTITY"
elif [ "${XPANEL_ADHOC_SIGN:-0}" = 1 ]; then
  set -- --timestamp=none --sign -
else
  ./Tools/make_signing.sh
  KC="$(pwd)/signing/xpanel-signing.keychain-db"
  security unlock-keychain -p xpanel-local "$KC"
  ID=$(security find-identity -p codesigning "$KC" | awk '/XPanel Local Signing/ {print $2; exit}')
  set -- --options runtime --timestamp=none --keychain "$KC" --sign "$ID"
fi
SPARKLE_VERSION="$FRAMEWORK/Versions/B"
codesign --force "$@" "$SPARKLE_VERSION/Autoupdate"
codesign --force "$@" "$SPARKLE_VERSION/Updater.app"
codesign --force "$@" "$SPARKLE_VERSION/XPCServices/Installer.xpc"
codesign --force "$@" --preserve-metadata=entitlements "$SPARKLE_VERSION/XPCServices/Downloader.xpc"
codesign --force "$@" "$FRAMEWORK"
if [ $PROFILE = 1 ]; then
  ENT="$(mktemp -t xpanel-ent).plist"
  cat > "$ENT" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.get-task-allow</key><true/></dict></plist>
EOF
  codesign --force "$@" --entitlements "$ENT" "$APP"
  rm -f "$ENT"
else
  codesign --force "$@" "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Готово: $(cd "$BUILD_DIR" && pwd)/$(basename "$APP")"
