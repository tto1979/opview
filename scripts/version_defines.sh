#!/usr/bin/env bash
#
# version_defines.sh — the version the app shows (lib/top/version.dart), for flutter build: pubspec.yaml's, and the
# commit it's built from with its date (Taiwan's), as the builds between two releases all have the same version
#
# And the build number, which is what Android goes by: an older one doesn't install over a newer. From the version, 0.2.1
# is 201 and 1.12.3 is 11203 (it was 1 for all of them), so the builds between two releases still install over each other
#
# And the repository it's built from, whose releases the app looks at for a newer one (lib/top/services/topview_releases.dart): a
# build of tto1979/opview asks for tto1979's, one of CT921/opview for CT921's. CT921's when it isn't one of GitHub's
#
#   flutter build apk --release $(scripts/version_defines.sh)
#
set -euo pipefail

cd "$(dirname "$0")/.."
version=$(sed -n 's/^version: *//p' pubspec.yaml)
if ! [[ "$version" =~ ^([0-9]{1,4})\.([0-9]{1,2})\.([0-9]{1,2})$ ]]; then
  echo "pubspec.yaml's version is $version: x.y.z, with y and z up to 99" >&2
  exit 1
fi
build=$((10#${BASH_REMATCH[1]} * 10000 + 10#${BASH_REMATCH[2]} * 100 + 10#${BASH_REMATCH[3]}))
commit=$(git rev-parse --short=7 HEAD)
date=$(TZ=Asia/Taipei git log -1 --date=format-local:%Y-%m-%d --format=%cd)
origin=$(git remote get-url origin 2> /dev/null || true)
repo=${GITHUB_REPOSITORY:-$(sed -nE 's#^(https://([^@/]*@)?|ssh://git@|git@)github\.com[:/]([^/]+/[^/]+)/?$#\3#p' <<< "$origin")}
repo=${repo%.git}
[[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || repo=CT921/opview
echo "--dart-define=TOPVIEW_VERSION=$version --dart-define=TOPVIEW_COMMIT=$commit --dart-define=TOPVIEW_DATE=$date --dart-define=TOPVIEW_REPO=$repo --build-number=$build"
