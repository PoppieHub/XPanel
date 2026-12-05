#!/bin/sh
# Агент сканеров для серверов: статические бинарники Linux amd64 и arm64 в папку из аргумента.
# Без cgo и с -trimpath: сборка не зависит от машины, на сервере не нужны библиотеки.
set -e
OUT="${1:?Usage: $0 OUT_DIR}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
cd "$(dirname "$0")"
for ARCH in amd64 arm64; do
  CGO_ENABLED=0 GOOS=linux GOARCH=$ARCH go build -trimpath -ldflags="-s -w" -o "$OUT/xpanel-scanwatch-linux-$ARCH" .
done
