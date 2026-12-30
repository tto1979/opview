#!/usr/bin/env bash
#
# check_apk.sh — whether an APK is this commit's topview, before it's signed (.github/actions/sign): its package, version and
# version code, the commit the app shows with its version, the repository its newer ones are in, and not one for debugging
#
#   scripts/check_apk.sh app-release.apk
#
set -euo pipefail

apk=$(realpath "$1")
cd "$(dirname "$0")/.."
aapt2=$(find "$ANDROID_HOME/build-tools" -name aapt2 | sort -V | tail -1)
info=$("$aapt2" dump badging "$apk")
grep -E "^(package|sdkVersion|minSdkVersion|targetSdkVersion|application:|launchable-activity|native-code)" <<< "$info"
unzip -l "$apk" | grep -E "AndroidManifest|classes|lib/|mipmap-anydpi" | head -20 || true

defines=$(scripts/version_defines.sh)
echo "version: $defines"
version=$(sed -E 's/.*TOPVIEW_VERSION=([^ ]+).*/\1/' <<< "$defines")
commit=$(sed -E 's/.*TOPVIEW_COMMIT=([^ ]+).*/\1/' <<< "$defines")
wrong() {
  echo "::error::$1"
  exit 1
}

is="name='com.ct921.topview' versionCode='${defines##*=}' versionName='$version'"
grep -qF "package: $is " <<< "$info" || wrong "not the topview of this commit, which has $is"
if grep -q "^application-debuggable" <<< "$info"; then wrong "a debug build"; fi
code=$(mktemp)
unzip -p "$apk" lib/arm64-v8a/libapp.so > "$code"
grep -aqF "$commit" "$code" || wrong "the app doesn't have the commit to show with its version, $commit (scripts/version_defines.sh)"
repo=$(sed -E 's/.*TOPVIEW_REPO=([^ ]+).*/\1/' <<< "$defines")
grep -aqF "$repo" "$code" || wrong "the app doesn't have the repository its newer ones are in, $repo (scripts/version_defines.sh)"
rm "$code"
echo "it's topview $version, $commit, newer ones from $repo"
