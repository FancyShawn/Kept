#!/bin/bash
# Run from the repository root. Use Sparkle's SwiftPM archive and published checksum.
set -euo pipefail
sparkle=build/sparkle-2.11.2
frameworks="$sparkle/Sparkle.xcframework/macos-arm64_x86_64"
archive=build/Sparkle-2.11.2.zip
mkdir -p build
if [[ ! -f "$archive" ]]; then
    curl --fail --location --proto '=https' --retry 2 --max-time 240 -o "$archive.part" \
        https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-for-Swift-Package-Manager.zip
    mv "$archive.part" "$archive"
fi
echo "0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68  $archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$sparkle"
