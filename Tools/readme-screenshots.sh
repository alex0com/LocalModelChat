#!/bin/bash
# Takes the README's screenshots in the iOS Simulator into docs/screenshots/.
#
#     Tools/readme-screenshots.sh                    # iPhone 18 Pro
#     Tools/readme-screenshots.sh "iPhone 18 Pro Max"
#
# Starts the mock server (Tools/MockServer, port 8080, model Qwen3-8B), installs the app fresh in
# the simulator, sets a clean status bar (9:41, full battery) and runs
# LocalModelChatUITests/ScreenshotTests. Port 8080 must be free.
set -euo pipefail
cd "$(dirname "$0")/.."

DEVICE=${1:-iPhone 18 Pro}
OUT="$PWD/docs/screenshots"
mkdir -p "$OUT" build

BUNDLE=$(sed -n 's/^PRODUCT_BUNDLE_IDENTIFIER *= *//p' Config/Local.xcconfig 2>/dev/null | tr -d '[:space:]')
BUNDLE=${BUNDLE:-$(sed -n 's/^PRODUCT_BUNDLE_IDENTIFIER *= *//p' Config/Signing.xcconfig | tr -d '[:space:]')}

python3 Tools/MockServer/mock_server.py --port 8080 --model Qwen3-8B --vision --tps 120 > build/mock-server.log 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null || true' EXIT
sleep 1

# The simulator with that name on the newest iOS.
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
name = sys.argv[1]
runtimes = json.load(sys.stdin)["devices"]
found = [(key, d["udid"]) for key, devices in runtimes.items() if "iOS" in key for d in devices if d["name"] == name]
key = lambda item: [int(n) for n in item[0].rsplit("iOS-", 1)[1].split("-")]
print(max(found, key=key)[1] if found else "")
' "$DEVICE")
[ -n "$UDID" ] || { echo "error: no simulator named $DEVICE"; exit 1; }
DEVICE=$UDID

xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl uninstall "$DEVICE" "$BUNDLE" 2>/dev/null || true
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 \
    --cellularMode active --cellularBars 4 --wifiBars 3 --dataNetwork wifi

xcodegen generate --quiet
TEST_RUNNER_README_SCREENSHOTS=1 TEST_RUNNER_SNAPSHOT_DIR="$OUT" \
xcodebuild test -project LocalModelChat.xcodeproj -scheme LocalModelChat \
    -destination "platform=iOS Simulator,id=$DEVICE" \
    -only-testing:LocalModelChatUITests/ScreenshotTests \
    -skipPackagePluginValidation -skipMacroValidation \
    | tee build/screenshots.log | grep -E "error:|Test Case .*(passed|failed)|TEST (SUCCEEDED|FAILED)" || true

xcrun simctl status_bar "$DEVICE" clear
ls -1 "$OUT"
