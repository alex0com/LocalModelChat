#!/bin/bash
# Takes screenshots of a connected iPhone or iPad into docs/screenshots/.
#
#     Tools/screenshot.sh                 # one screenshot, named by date and time
#     Tools/screenshot.sh terminal        # one screenshot named terminal.png
#     Tools/screenshot.sh --loop          # press Return for each screenshot; type a name first to
#                                         # name it, or q to quit
#
# Options:
#     --device <name|udid>   which device (default: the first connected physical iPhone or iPad)
#     --out <folder>         where to save (default: docs/screenshots)
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=docs/screenshots
DEVICE=""
LOOP=0
NAME=""
while [ $# -gt 0 ]; do
    case "$1" in
        --loop) LOOP=1 ;;
        --device) DEVICE="$2"; shift ;;
        --out) OUT="$2"; shift ;;
        -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) NAME="$1" ;;
    esac
    shift
done
mkdir -p "$OUT"

# The first connected physical iPhone or iPad.
if [ -z "$DEVICE" ]; then
    JSON=$(mktemp)
    xcrun devicectl list devices --quiet --json-output "$JSON" >/dev/null 2>&1 || true
    DEVICE=$(python3 - "$JSON" <<'EOF'
import json, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    devices = []
for d in devices:
    props = d.get("hardwareProperties", {})
    conn = d.get("connectionProperties", {})
    if props.get("reality") == "physical" and props.get("deviceType") in ("iPhone", "iPad") \
            and conn.get("tunnelState") != "unavailable" and conn.get("pairingState") == "paired":
        print(props.get("udid") or d.get("identifier"))
        break
EOF
)
    rm -f "$JSON"
    [ -n "$DEVICE" ] || { echo "error: no connected iPhone or iPad. Connect one (USB or the same Wi-Fi) and unlock it."; exit 1; }
fi

# Saves one screenshot as <name>.png (or a timestamp), never overwriting an existing file.
capture() {
    local name="${1:-$(date +%Y%m%d-%H%M%S)}"
    name="${name%.png}"
    local file="$OUT/$name.png"
    local n=2
    while [ -e "$file" ]; do file="$OUT/$name-$n.png"; n=$((n + 1)); done
    if xcrun devicectl device capture screenshot --device "$DEVICE" --destination "$file" --quiet >/dev/null 2>&1; then
        echo "Saved $file"
    else
        echo "error: the screenshot failed (is the device unlocked?)"
        return 1
    fi
}

if [ $LOOP = 0 ]; then
    capture "$NAME"
    exit
fi

echo "Saving to $OUT. Press Return for a screenshot, type a name and Return to name it, q to quit."
while true; do
    printf "> "
    IFS= read -r line || break
    case "$line" in
        q|quit|exit) break ;;
        *) capture "$line" || true ;;
    esac
done
