#!/bin/bash
# Makes a certificate to sign LiveScribe on this Mac, and puts it in the login keychain.
# With a fixed signature, macOS keeps the sound permission after a new build.
set -euo pipefail

name="LiveScribe Local"
if security find-identity -p codesigning | grep -qF "\"$name\""; then
  echo "The certificate \"$name\" is already in the keychain."
  exit 0
fi

work=$(mktemp -d)
trap 'rm -f "$work/key.pem" "$work/cert.pem" "$work/cert.p12" "$work/config"; rmdir "$work"' EXIT
umask 077

cat > "$work/config" <<EOF
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = $name
[extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

# The openssl of macOS makes files that the keychain can read. Other versions possibly do not.
openssl=/usr/bin/openssl
"$openssl" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/config" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
# This password protects the file only until the import is complete.
password=$("$openssl" rand -hex 16)
export password
"$openssl" pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/cert.pem" \
  -out "$work/cert.p12" -passout env:password
security import "$work/cert.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$password" -T /usr/bin/codesign >/dev/null

echo "Done. If macOS asks for the key at the next build, enter your password and click Always Allow."
