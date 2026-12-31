#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
number="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
if [[ "${1:-}" == next ]]; then
    next="${2:?用法: bash Scripts/release.sh next 0.10.1}"
    [[ "$next" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
    awk -v current="$version" -v nextVersion="$next" 'BEGIN {
        split(current,a,"[.]"); split(nextVersion,b,"[.]")
        for (i=1;i<=3;i++) if (a[i]+0 != b[i]+0) exit (a[i]+0 > b[i]+0)
    }' || { echo "版本号不能低于 $version" >&2; exit 1; }
    [[ "$(grep -m 1 '^## ' CHANGELOG.md)" == "## $version ($number)" ]] || { echo "请先完成当前版本的更新日志" >&2; exit 1; }
    plutil -replace CFBundleShortVersionString -string "$next" Resources/Info.plist
    plutil -replace CFBundleVersion -string "$((number+1))" Resources/Info.plist
    echo "请在 CHANGELOG.md 顶部添加 ## $next ($((number+1))) 和本次更新内容"
    exit 0
fi
channel="${1:-stable}"
[[ "$channel" == stable || "$channel" == beta ]] || { echo "支持 stable 或 beta" >&2; exit 1; }
[[ "${KEPT_SIGN_IDENTITY:?需要 Developer ID Application 签名}" == "Developer ID Application:"* ]]
[[ "${KEPT_FEED_URL:?需要更新地址}" == https://*/appcast.xml ]]
: "${KEPT_NOTARY_PROFILE:?需要公证凭据的钥匙串配置名}"
source Scripts/sparkle.sh
export KEPT_PUBLIC_KEY
KEPT_PUBLIC_KEY="$("$sparkle/bin/generate_keys" --account local.shawn.kept -p)"
out=build/releases
name="Kept-$version-$number"
[[ ! -e "$out/$name.zip" ]] || { echo "构建已存在，请递增构建号" >&2; exit 1; }
mkdir -p "$out"
stage="$(mktemp -d build/release-XXXXXX)"
export APP_PATH="$stage/在册.app"
bash build.sh
ditto -c -k --keepParent "$APP_PATH" "$stage/notarize.zip"
xcrun notarytool submit "$stage/notarize.zip" --keychain-profile "$KEPT_NOTARY_PROFILE" --wait
xcrun stapler staple "$APP_PATH"
xcrun stapler validate "$APP_PATH"
ditto -c -k --keepParent "$APP_PATH" "$out/$name.zip"
awk '/^## / { if (++n == 2) exit; next } n == 1 {print}' CHANGELOG.md > "$out/$name.md"
options=(--account local.shawn.kept --versions "$number" --embed-release-notes --download-url-prefix "${KEPT_FEED_URL%/*}/")
if [[ "$channel" == beta ]]; then options+=(--channel beta); fi
"$sparkle/bin/generate_appcast" "${options[@]}" "$out"
"$sparkle/bin/sign_update" --account local.shawn.kept --verify "$out/appcast.xml"
echo "已在 $out 生成签名更新，请核对归档和 appcast.xml。未上传。"
