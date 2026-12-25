#!/bin/bash
# Run once, by the maintainer. Creates the certificate and the update key that
# releases are signed with, stores them as GitHub secrets, and writes the
# public half into Info.plist. See docs/adr/0007.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="tusharxclaude/eyelid"
PLIST="Eyelid/Resources/Info.plist"
OUT="${1:-$HOME/eyelid-release-keys}"

if [ -e "$OUT" ]; then
    echo "$OUT already exists. New keys would cut existing users off from updates, so nothing was changed." >&2
    exit 1
fi
if [ -n "$(plutil -extract SUPublicEDKey raw "$PLIST")" ]; then
    echo "$PLIST already has an update key. Nothing was changed." >&2
    exit 1
fi
gh auth status >/dev/null

umask 077
mkdir -p "$OUT"

# 20 years: macOS ties the Input Monitoring grant to this exact certificate.
cat > "$OUT/certificate.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = v3
prompt = no
[dn]
CN = Eyelid Release Signing
[v3]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF
/usr/bin/openssl rand -hex 24 | tr -d '\n' > "$OUT/certificate-password.txt"
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$OUT/certificate.cnf" \
    -keyout "$OUT/certificate-key.pem" -out "$OUT/certificate.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$OUT/certificate-key.pem" -in "$OUT/certificate.pem" \
    -out "$OUT/certificate.p12" -passout "file:$OUT/certificate-password.txt"
rm "$OUT/certificate-key.pem" "$OUT/certificate.cnf"

# The format of Sparkle's generate_keys, without going through the keychain.
swift -e 'import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString())
print(key.publicKey.rawRepresentation.base64EncodedString())' > "$OUT/keys.txt"
sed -n 1p "$OUT/keys.txt" | tr -d '\n' > "$OUT/sparkle-private-key.txt"
PUBLIC_KEY="$(sed -n 2p "$OUT/keys.txt")"
rm "$OUT/keys.txt"

base64 -i "$OUT/certificate.p12" | gh secret set SIGNING_CERTIFICATE_P12 --repo "$REPO"
gh secret set SIGNING_CERTIFICATE_PASSWORD --repo "$REPO" < "$OUT/certificate-password.txt"
gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" < "$OUT/sparkle-private-key.txt"

# Not plutil, which would drop the comments. The key is the only empty string.
sed -i '' "s|<string></string>|<string>$PUBLIC_KEY</string>|" "$PLIST"

echo
echo "Done. Now:"
echo "1. Back up $OUT somewhere safe, such as a password manager, then delete it."
echo "   GitHub never shows secrets again. Without these files, a lost secret means"
echo "   every user has to download Eyelid again by hand."
echo "2. Commit $PLIST."
