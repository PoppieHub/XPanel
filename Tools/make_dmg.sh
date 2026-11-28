#!/bin/sh
set -eu

app=$1
output=$2
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

mkdir -p "$(dirname "$output")"
ditto "$app" "$stage/XPanel.app"
ln -s /Applications "$stage/Applications"
hdiutil create -ov -format UDZO -volname XPanel -srcfolder "$stage" "$output"
hdiutil verify "$output"
