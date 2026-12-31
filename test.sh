#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash Tests/UI/check-choices.sh
bash Tests/UI/check-scrollbars.sh
bash Tests/UI/check-design.sh
if [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p build
source Scripts/sources.sh
swiftc -j 4 -D KEPT_TESTING -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    "${core_sources[@]}" Tests/Smoke.swift Tests/Core/*/*.swift -o build/smoke
build/smoke
