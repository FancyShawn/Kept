#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
bundle="${APP_PATH:-在册.app}"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Samples" build
target="$(uname -m)-apple-macosx14.0"
executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' Info.plist)"
swiftc -swift-version 5 -target "$target" -j 4 Sources/*.swift -o "$app/MacOS/$executable"
cp Info.plist "$app/"
while read -r id url || [ -n "$id" ]; do
    cp "Samples/$id.jpg" "$app/Resources/Samples/"
done < Samples.txt
cp Samples.txt AnnualInventory.html "$app/Resources/"
if [ -f Icon.swift ]; then
    swiftc -target "$target" Icon.swift -o build/icon
    build/icon
    cp build/KeptMark.png "$app/Resources/"
    iconutil -c icns build/AppIcon.iconset -o "$app/Resources/AppIcon.icns"
fi
codesign --force --sign - "$bundle"
echo "Built $bundle"
