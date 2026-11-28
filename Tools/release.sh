#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

tag=$1
printf '%s\n' "$tag" | grep -Eq '^v[1-9][0-9]{0,3}\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$' || {
  echo 'Expected a release tag such as v1.2.3.' >&2
  exit 1
}
version=${tag#v}
stem="XPanel-update-$tag"
installer_name="XPanel-$tag.dmg"
: "${GITHUB_REPOSITORY:?}" "${GH_TOKEN:?}"
export GH_REPO="$GITHUB_REPOSITORY"
existing=$(gh release list --limit 100 --json tagName,isDraft,isLatest)
if printf '%s' "$existing" | jq -e --arg tag "$tag" 'any(.[]; .tagName == $tag and (.isDraft | not))' >/dev/null; then
  assets=$(gh release view "$tag" --json assets --jq '.assets[].name')
  for asset in "$installer_name" "$stem.zip" appcast.xml; do
    if ! printf '%s\n' "$assets" | grep -Fxq "$asset"; then
      echo "Published release $tag is missing $asset." >&2
      exit 1
    fi
  done
  echo "Release $tag and its update assets are already published."
  exit 0
fi

: "${SPARKLE_PRIVATE_KEY:?}" "${SPARKLE_PUBLIC_KEY:?}"

signing=${XPANEL_RELEASE_SIGNING:-developer-id}
case "$signing" in
  developer-id)
    : "${APPLE_CERTIFICATE_BASE64:?}" "${APPLE_CERTIFICATE_PASSWORD:?}"
    : "${APPLE_NOTARY_KEY_P8:?}" "${APPLE_NOTARY_KEY_ID:?}" "${APPLE_NOTARY_ISSUER_ID:?}"
    ;;
  adhoc) ;;
  *) echo "Unknown release signing mode: $signing" >&2; exit 1 ;;
esac

work=$(mktemp -d)
keychain="$work/signing.keychain-db"
trap 'if [ -f "$keychain" ]; then security delete-keychain "$keychain" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
umask 077
printf '%s\n' "$SPARKLE_PRIVATE_KEY" > "$work/sparkle.key"

identity=
adhoc=1
if [ "$signing" = developer-id ]; then
  adhoc=0
  printf '%s' "$APPLE_CERTIFICATE_BASE64" | base64 -D > "$work/certificate.p12"
  printf '%s\n' "$APPLE_NOTARY_KEY_P8" > "$work/notary.p8"
  password=$(openssl rand -hex 24)
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings -lut 21600 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  security import "$work/certificate.p12" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
  identity=$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application:/ {print $2; exit}')
  [ -n "$identity" ] || { echo 'The release certificate must be a Developer ID Application identity.' >&2; exit 1; }
fi
unset APPLE_CERTIFICATE_BASE64 APPLE_CERTIFICATE_PASSWORD APPLE_NOTARY_KEY_P8 SPARKLE_PRIVATE_KEY

release_url="https://github.com/$GITHUB_REPOSITORY/releases"
env -u GH_TOKEN -u APPLE_NOTARY_KEY_ID -u APPLE_NOTARY_ISSUER_ID \
  XPANEL_BUILD_DIR="$work/build" \
  XPANEL_RELEASE_VERSION="$version" XPANEL_UPDATE_FEED_URL="$release_url/latest/download/appcast.xml" \
  XPANEL_SPARKLE_PUBLIC_KEY="$SPARKLE_PUBLIC_KEY" XPANEL_SIGN_IDENTITY="$identity" XPANEL_SIGN_KEYCHAIN="$keychain" XPANEL_ADHOC_SIGN="$adhoc" \
  ./build.sh --universal

app="$work/build/XPanel.app"
for arch in arm64 x86_64; do lipo "$app/Contents/MacOS/XPanel" -verify_arch "$arch"; done
notarize() {
  xcrun notarytool submit "$1" --wait --output-format json --key "$work/notary.p8" \
    --key-id "$APPLE_NOTARY_KEY_ID" --issuer "$APPLE_NOTARY_ISSUER_ID" > "$work/notary-result.json"
  if ! jq -e '.status == "Accepted"' "$work/notary-result.json" >/dev/null; then
    jq -r '"Notarization: \(.status), submission \(.id)"' "$work/notary-result.json" >&2
    return 1
  fi
}

if [ "$signing" = developer-id ]; then
  ditto -c -k --keepParent "$app" "$work/notarization.zip"
  notarize "$work/notarization.zip"
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
fi

mkdir "$work/updates"
archive="$work/updates/$stem.zip"
installer="$work/$installer_name"
notes="$work/updates/$stem.md"
appcast="$work/updates/appcast.xml"
ditto -c -k --keepParent "$app" "$archive"
sh Tools/make_dmg.sh "$app" "$installer"
if [ "$signing" = developer-id ]; then
  codesign --force --timestamp --keychain "$keychain" --sign "$identity" "$installer"
  notarize "$installer"
  xcrun stapler staple "$installer"
  xcrun stapler validate "$installer"
fi

if [ "$(git cat-file -t "refs/tags/$tag")" = tag ]; then
  git for-each-ref --format='%(contents:subject)%0a%0a%(contents:body)' "refs/tags/$tag" > "$notes"
fi
if ! [ -s "$notes" ] || ! grep -q '[^[:space:]]' "$notes"; then
  printf 'XPanel %s\n' "$version" > "$notes"
fi

sparkle=.build/artifacts/sparkle/Sparkle/bin
"$sparkle/generate_appcast" --ed-key-file "$work/sparkle.key" --maximum-deltas 0 \
  --embed-release-notes --download-url-prefix "$release_url/download/$tag/" \
  --full-release-notes-url "$release_url/tag/$tag" -o "$appcast" "$work/updates"
python3 - "$appcast" "$archive" "$version" "$release_url/download/$tag/$stem.zip" <<'PY'
import base64
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

appcast, archive, version, download_url = sys.argv[1:]
namespace = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
item = ET.parse(appcast).find("channel/item")
assert item is not None and item.findtext(namespace + "version") == version, "Unexpected update version"
assert item.findtext("description"), "Missing release notes"
enclosure = item.find("enclosure")
assert enclosure is not None and len(base64.b64decode(enclosure.get(namespace + "edSignature", ""))) == 64, "Check the Sparkle signing key pair"
assert enclosure.get("url") == download_url, "Incorrect update download URL"
assert int(enclosure.get("length")) == Path(archive).stat().st_size, "Incorrect archive length"
PY
"$sparkle/sign_update" --verify --ed-key-file "$work/sparkle.key" "$appcast"

latest=$(printf '%s' "$existing" | jq -r '.[] | select(.isLatest) | .tagName')
make_latest=$(python3 - "$tag" "$latest" <<'PY'
import re
import sys

def version(tag):
    match = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", tag)
    return tuple(map(int, match.groups())) if match else ()

print("true" if version(sys.argv[1]) >= version(sys.argv[2]) else "false")
PY
)

if ! printf '%s' "$existing" | jq -e --arg tag "$tag" 'any(.[]; .tagName == $tag)' >/dev/null; then
  gh release create "$tag" --verify-tag --draft --title "XPanel $version" --notes-file "$notes"
fi
gh release upload "$tag" "$installer" "$archive" "$appcast" --clobber
gh release edit "$tag" --draft=false --latest="$make_latest" --notes-file "$notes"
