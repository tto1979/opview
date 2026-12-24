#!/usr/bin/env bash
#
# version_defines.sh — the version the app shows (lib/top/version.dart), for flutter build: pubspec.yaml's, and the
# commit it's built from with its date (Taiwan's), as the builds between two releases all have the same version
#
#   flutter build apk --release $(scripts/version_defines.sh)
#
set -euo pipefail

cd "$(dirname "$0")/.."
version=$(sed -n 's/^version: *//p' pubspec.yaml)
commit=$(git rev-parse --short=7 HEAD)
date=$(TZ=Asia/Taipei git log -1 --date=format-local:%Y-%m-%d --format=%cd)
echo "--dart-define=TOPVIEW_VERSION=$version --dart-define=TOPVIEW_COMMIT=$commit --dart-define=TOPVIEW_DATE=$date"
