#!/bin/sh
# Локальный самоподписанный сертификат для подписи XPanel.
# Нужен, чтобы macOS узнавала приложение после пересборки и не спрашивала доступ к связке ключей заново.
set -e
cd "$(dirname "$0")/.."
DIR=signing
KC="$(pwd)/$DIR/xpanel-signing.keychain-db"
PASS=xpanel-local
NAME="XPanel Local Signing"
[ -f "$KC" ] && exit 0
mkdir -p "$DIR"
TMP=$(mktemp -d)
cat > "$TMP/cfg" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
OU = XPANELLOCAL
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cfg" 2>/dev/null
openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:$PASS -name "$NAME" 2>/dev/null \
  || openssl pkcs12 -legacy -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:$PASS -name "$NAME"
security create-keychain -p $PASS "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p $PASS "$KC"
security import "$TMP/id.p12" -k "$KC" -P $PASS -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $PASS "$KC" >/dev/null
rm -rf "$TMP"
echo "Создан сертификат подписи: $NAME"
