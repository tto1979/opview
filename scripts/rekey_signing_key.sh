#!/usr/bin/env bash
# TOP: one-off, for a lost passphrase: topview's signing key, the same key (its certificate checked), under a new one.
# The keystore's and the key's passwords and the file's encryption become NEW's, so TOPVIEW_KEY_PASSPHRASE can be set
# to it (key.properties gives it as both passwords). Run by the "Rekey signing key" workflow with the passphrases in
# the environment only (OLD, NEW); neither is printed.
set -euo pipefail

enc=${1:-android/app/topview.jks.enc}
: "${OLD:?OLD (the passphrase now, TOPVIEW_KEY_PASSPHRASE) not set}"
: "${NEW:?NEW (the new passphrase, TOPVIEW_NEW_PASSPHRASE) not set}"
if [ "${#NEW}" -lt 12 ]; then
  echo "the new passphrase is shorter than 12 characters" >&2
  exit 1
fi
if [ "$NEW" = "$OLD" ]; then
  echo "the new passphrase is the one it has" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
crypt() { openssl enc -aes-256-cbc -pbkdf2 -iter 200000 "$@"; }  # as CI and Release decrypt it
fingerprint() { keytool -list -v -keystore "$1" -storepass:env "$2" -alias topview | grep -E '^[[:space:]]*SHA256:'; }

crypt -d -in "$enc" -out "$work/key.jks" -pass env:OLD
before=$(fingerprint "$work/key.jks" OLD)
type=$(keytool -list -keystore "$work/key.jks" -storepass:env OLD | sed -n 's/^Keystore type: //p')

keytool -storepasswd -keystore "$work/key.jks" -storepass:env OLD -new:env NEW
if [ "$type" != PKCS12 ]; then  # a JKS one has the key's own password too (a PKCS12 one's goes with the store's)
  keytool -keypasswd -alias topview -keystore "$work/key.jks" -storepass:env NEW -keypass:env OLD -new:env NEW
fi

after=$(fingerprint "$work/key.jks" NEW)
if [ "$before" != "$after" ]; then
  echo "not the same key after the change" >&2
  exit 1
fi
# the key opens with NEW, as the build's signing config gives it (a certificate request needs the private key)
keytool -certreq -alias topview -keystore "$work/key.jks" -storepass:env NEW -keypass:env NEW > /dev/null

crypt -salt -in "$work/key.jks" -out "$work/key.jks.enc" -pass env:NEW
crypt -d -in "$work/key.jks.enc" -pass env:NEW | cmp -s - "$work/key.jks"
mv "$work/key.jks.enc" "$enc"
echo "the same key ($(echo "$after" | tr -d '[:space:]')), now under the new passphrase"
