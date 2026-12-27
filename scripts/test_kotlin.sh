#!/usr/bin/env bash
#
# test_kotlin.sh — the tests of what's in Kotlin and has nothing of Android in it: no phone, nor Gradle. Needs kotlinc and java
# (GitHub's runners have them)
#
set -euo pipefail

cd "$(dirname "$0")/.."
main=android/app/src/main/kotlin/com/ct921/topview
test=android/app/src/test/kotlin/com/ct921/topview
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
for name in VoiceChoice; do
  kotlinc -Werror "$main/$name.kt" "$test/${name}Test.kt" -include-runtime -d "$out/$name.jar"
  java -cp "$out/$name.jar" "com.ct921.topview.${name}TestKt"
done
