#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
bundle="build/在册智能体验.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Samples"
sources=()
for path in Sources/*.swift; do
    if [[ "$path" != "Sources/Main.swift" ]]; then sources+=("$path"); fi
done
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -whole-module-optimization -Onone -num-threads 4 "${sources[@]}" Tests/UI/SmartPreview.swift -o "$app/MacOS/SmartPreview"
cp Info.plist "$app/"
plutil -replace CFBundleIdentifier -string local.shawn.kept.smartpreview "$app/Info.plist"
plutil -replace CFBundleExecutable -string SmartPreview "$app/Info.plist"
plutil -replace CFBundleName -string 在册智能体验 "$app/Info.plist"
plutil -replace CFBundleDisplayName -string 在册智能体验 "$app/Info.plist"
plutil -remove CFBundleDocumentTypes "$app/Info.plist"
plutil -remove UTExportedTypeDeclarations "$app/Info.plist"
cp Samples/*.jpg Samples/*.mp4 "$app/Resources/Samples/"
if [ -f build/KeptMark.png ]; then cp build/KeptMark.png "$app/Resources/"; fi
if [ -f build/AppIcon.icns ]; then cp build/AppIcon.icns "$app/Resources/"; fi
cp Samples.txt "$app/Resources/"
codesign --force --sign - "$bundle"
"$app/MacOS/SmartPreview" --verify
