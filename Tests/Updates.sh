#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
umask 077
mkdir -p build
stage="$(mktemp -d build/update-qa-XXXXXX)"
trap 'rm -rf "$stage"' EXIT
export KEPT_SIGN_IDENTITY=- APP_PATH="$stage/在册.app"
export KEPT_FEED_URL="https://updates.invalid/appcast.xml"
export KEPT_PUBLIC_KEY
KEPT_PUBLIC_KEY="$(swift -e '
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile:CommandLine.arguments[1],atomically:true,encoding:.utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
' "$stage/seed")"
bash build.sh
source Scripts/sparkle.sh
number="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
mkdir "$stage/feed"
zip="$stage/feed/Kept-$number.zip"
ditto -c -k --keepParent "$APP_PATH" "$zip"
cp CHANGELOG.md "$stage/feed/Kept-$number.md"
"$sparkle/bin/generate_appcast" --ed-key-file "$stage/seed" --versions "$number" --channel beta --embed-release-notes --download-url-prefix https://updates.invalid/ "$stage/feed"
feed="$stage/feed/appcast.xml"
"$sparkle/bin/sign_update" --ed-key-file "$stage/seed" --verify "$feed"
signature="$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")"
"$sparkle/bin/sign_update" --ed-key-file "$stage/seed" --verify "$zip" "$signature"
grep -q "<sparkle:version>$number</sparkle:version>" "$feed"
grep -q '<sparkle:channel>beta</sparkle:channel>' "$feed"
grep -q 'local.shawn.kept' "$feed"
grep -q 'https://updates.invalid/Kept-' "$feed"
echo 'PASS · embedded Sparkle, beta channel, bundle identity, feed and archive signatures'
