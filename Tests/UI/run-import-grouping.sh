#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p build
tmp="$(mktemp -d build/import-grouping-test-XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/ImportGroupingTest.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
ln -s "$PWD/Samples" "$app/Resources/Samples"
sources=()
for path in Sources/*.swift; do
    if [[ "$path" != "Sources/Main.swift" ]]; then sources+=("$path"); fi
done
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -j 4 "${sources[@]}" Tests/UI/ImportGroupingTests.swift -o "$app/MacOS/ImportGroupingTest"
"$app/MacOS/ImportGroupingTest" --sample-preview "$@"
