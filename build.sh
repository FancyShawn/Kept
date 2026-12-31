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
executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' Resources/Info.plist)"
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
number="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
[[ "$(grep -m 1 '^## ' CHANGELOG.md)" == "## $version ($number)" ]] || { echo "请同步 Info.plist 和更新日志" >&2; exit 1; }
flags=(-swift-version 5 -whole-module-optimization -Onone -num-threads 4)
identity="${KEPT_SIGN_IDENTITY:--}"
sign=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then sign+=(--options runtime --timestamp); fi
if [[ -n "${KEPT_FEED_URL:-}${KEPT_PUBLIC_KEY:-}" ]]; then
    [[ "$KEPT_FEED_URL" =~ ^https://[^/@[:space:]]+/[^[:space:]]+$ && "$KEPT_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "需要 HTTPS 更新地址和 Ed25519 公钥" >&2; exit 1; }
    source Scripts/sparkle.sh
    flags+=(-F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi
source Scripts/sources.sh
swiftc "${flags[@]}" -target "$target" Sources/Main.swift "${sources[@]}" -o "$app/MacOS/$executable"
cp Resources/Info.plist "$app/"
if [[ -n "${KEPT_FEED_URL:-}" ]]; then
    plist="$app/Info.plist"
    plutil -insert SUFeedURL -string "$KEPT_FEED_URL" "$plist"
    plutil -insert SUPublicEDKey -string "$KEPT_PUBLIC_KEY" "$plist"
    for key in SUEnableAutomaticChecks SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
        plutil -insert "$key" -bool YES "$plist"
    done
    for key in SUAutomaticallyUpdate SUAllowsPackageUpdates SUAllowsKeyRotationBeforeExtraction; do
        plutil -insert "$key" -bool NO "$plist"
    done
    embedded="$app/Frameworks/Sparkle.framework"
    ditto "$frameworks/Sparkle.framework" "$embedded"
    cp "$sparkle/LICENSE" "$app/Resources/Sparkle-LICENSE"
    if [[ "$identity" != "-" ]]; then
        for helper in "$embedded"/Versions/B/{XPCServices/*.xpc,Autoupdate,Updater.app}; do
            codesign "${sign[@]}" --preserve-metadata=entitlements "$helper"
        done
        codesign "${sign[@]}" "$embedded"
    fi
fi
cp CHANGELOG.md LICENSE NOTICE "$app/Resources/"
mkdir -p "$app/Resources/Legal/LICENSES"
cp Legal/{PRIVACY,COMMERCIAL,COMMERCIAL-AGREEMENT,TRADEMARK,THIRD_PARTY_NOTICES}.md "$app/Resources/Legal/"
cp Legal/LICENSES/*.txt "$app/Resources/Legal/LICENSES/"
cp Design/在册-使用手册.md "$app/Resources/Manual.md"
cp Brand/README/details.jpg "$app/Resources/WelcomeGallery.jpg"
while read -r id url || [ -n "$id" ]; do
    cp "Resources/Samples/$id.jpg" "$app/Resources/Samples/"
done < Resources/Samples.txt
cp Resources/Samples/*.mp4 "$app/Resources/Samples/"
cp Resources/Samples.txt Resources/AnnualInventory.html "$app/Resources/"
if [ -f Scripts/Icon.swift ]; then
    swiftc -target "$target" Scripts/Icon.swift -o build/icon
    build/icon
    cp build/KeptMark.png "$app/Resources/"
    iconutil -c icns build/AppIcon.iconset -o "$app/Resources/AppIcon.icns"
fi
codesign "${sign[@]}" "$bundle"
codesign --verify --deep --strict "$bundle"
echo "Built $bundle $version ($number)"
