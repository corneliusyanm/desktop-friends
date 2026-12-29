#!/bin/bash
# Makes the self-signed "Desktop Friends Dev" certificate and puts it in your login keychain,
# so macOS remembers the browser permission across rebuilds. Run it once, yourself.
# It only signs apps on this Mac. Nothing leaves the machine, and it is not marked as trusted.
# To undo: delete "Desktop Friends Dev" in Keychain Access (login, My Certificates).
set -euo pipefail
NAME="Desktop Friends Dev"
KEYCHAIN=${1:-$(security login-keychain | tr -d ' "')}

if security find-identity -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\""; then
  echo "\"$NAME\" already exists, nothing to do."
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
PASS=$(/usr/bin/openssl rand -hex 16)  # only for the short trip into the keychain
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
  -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/cert.p12" -passout "pass:$PASS"
# Only codesign may use the key.
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
security find-identity -p codesigning "$KEYCHAIN" | grep -q "\"$NAME\"" && echo "Made \"$NAME\". Now run: make run"
