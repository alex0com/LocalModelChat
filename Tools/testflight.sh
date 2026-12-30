#!/bin/bash
# Archives Local Model Chat (Release) and uploads it to App Store Connect for TestFlight.
#
#     Tools/testflight.sh              # archive and upload
#     Tools/testflight.sh --no-upload  # archive and export build/testflight/LocalModelChat.ipa only
#
# Needs:
# - Config/Local.xcconfig with your DEVELOPMENT_TEAM and PRODUCT_BUNDLE_IDENTIFIER
#   (copy Config/Local.xcconfig.example).
# - An app in App Store Connect with that bundle ID (My Apps → + → New App).
# - Xcode signed in to the team's Apple account (Xcode → Settings → Accounts), or an App Store
#   Connect API key in ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID.
# - XcodeGen: brew install xcodegen
#
# The build number is the date and time (YYYYMMDD.HHMM) unless BUILD_NUMBER is set; the version
# is MARKETING_VERSION in Config/Shared.xcconfig.
set -euo pipefail
cd "$(dirname "$0")/.."

UPLOAD=1
[ "${1:-}" = "--no-upload" ] && UPLOAD=0

LOCAL=Config/Local.xcconfig
[ -f "$LOCAL" ] || { echo "error: $LOCAL is missing. Copy Config/Local.xcconfig.example and set your team and bundle ID."; exit 1; }
TEAM=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' "$LOCAL" | tr -d '[:space:]')
BUNDLE=$(sed -n 's/^PRODUCT_BUNDLE_IDENTIFIER *= *//p' "$LOCAL" | tr -d '[:space:]')
[ -n "$TEAM" ] || { echo "error: set DEVELOPMENT_TEAM in $LOCAL"; exit 1; }
BUILD=${BUILD_NUMBER:-$(date +%Y%m%d.%H%M)}
VERSION=$(sed -n 's/^MARKETING_VERSION *= *//p' Config/Shared.xcconfig | tr -d '[:space:]')

AUTH=()
if [ -n "${ASC_KEY_PATH:-}" ]; then
    AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

ARCHIVE=build/LocalModelChat.xcarchive
EXPORT=build/testflight
echo "Local Model Chat $VERSION ($BUILD), $BUNDLE, team $TEAM"

xcodegen generate --quiet

mkdir -p build
rm -rf "$ARCHIVE"
xcodebuild archive \
    -project LocalModelChat.xcodeproj -scheme LocalModelChat -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} \
    CURRENT_PROJECT_VERSION="$BUILD" \
    | tee build/archive.log | grep -E "error:|warning: .*(sign|provision)|ARCHIVE (SUCCEEDED|FAILED)" || true
[ -d "$ARCHIVE" ] || { echo "error: the archive failed; see build/archive.log"; exit 1; }

OPTIONS=build/ExportOptions.plist
sed "s/TEAM_ID/$TEAM/" Tools/ExportOptions.plist > "$OPTIONS"
if [ $UPLOAD = 0 ]; then
    plutil -replace destination -string export "$OPTIONS"
fi

rm -rf "$EXPORT"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -exportPath "$EXPORT" \
    -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} \
    | tee build/export.log | grep -E "error:|Uploaded|EXPORT (SUCCEEDED|FAILED)|Progress" || true
grep -q "EXPORT SUCCEEDED" build/export.log || { echo "error: export failed; see build/export.log"; exit 1; }

if [ $UPLOAD = 1 ]; then
    echo "Uploaded Local Model Chat $VERSION ($BUILD). It appears in App Store Connect → TestFlight after processing (usually 5–30 minutes)."
else
    echo "Exported $EXPORT/$(ls "$EXPORT" | grep -m1 '\.ipa$'). Upload it with Transporter or rerun without --no-upload."
fi
