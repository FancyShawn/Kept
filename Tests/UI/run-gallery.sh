#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p build
tmp="$(mktemp -d build/gallery-test-XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/GalleryTest.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
ln -s "$PWD/Samples" "$app/Resources/Samples"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string local.shawn.kept.gallerytest "$app/Info.plist"
plutil -replace CFBundleExecutable -string GalleryTest "$app/Info.plist"
cp CHANGELOG.md Brand/KeptMark.png "$app/Resources/"
cp Brand/README/details.jpg "$app/Resources/WelcomeGallery.jpg"
cp Design/在册-使用手册.md "$app/Resources/Manual.md"
if [[ -f build/KeptMark.png ]]; then cp build/KeptMark.png "$app/Resources/"; fi
sources=()
for path in Sources/*.swift; do
    if [[ "$path" != "Sources/Main.swift" ]]; then sources+=("$path"); fi
done
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -j 4 "${sources[@]}" Tests/UI/GalleryInteractionTests.swift -o "$app/MacOS/GalleryTest"
# Reuse the executable, never the process, defaults or test library.
if [[ "${1:-}" == --suite ]]; then
    shift
    for task in onboarding default menus projects workbench gallery-search video-skim preview trash-tabs import-menu usage choices appearance navigation photo-storage; do
        echo "Testing $task"
        if [[ "$task" == default ]]; then
            "$app/MacOS/GalleryTest" --sample-preview "$@"
        else
            "$app/MacOS/GalleryTest" --sample-preview "--$task" "$@"
        fi
    done
    for preference in Always Automatic WhenScrolling; do
        echo "Testing scrollers ($preference)"
        "$app/MacOS/GalleryTest" --sample-preview --scrollbars -AppleShowScrollBars "$preference" "$@"
    done
else
    "$app/MacOS/GalleryTest" --sample-preview "$@"
fi
