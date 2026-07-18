#!/usr/bin/env bash
# Archives PowerCore and uploads it to App Store Connect / TestFlight.
# Re-run this for every new TestFlight build.
#
# Prerequisites (one-time, see PLANNING doc / this session's TestFlight
# plan for the full walkthrough):
#   1. Apple Developer Program enrollment (paid, apple.com/developer).
#   2. An App Store Connect API key: Users and Access > Integrations >
#      App Store Connect API > Generate API Key (role: App Manager).
#      Download the .p8 once, place it at:
#        ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
#   3. An app record created in App Store Connect matching
#      PRODUCT_BUNDLE_IDENTIFIER (com.powercore.toys.app).
#   4. The real paid team selected in Xcode's Signing & Capabilities (not
#      "Personal Team" -- Personal Team can't upload to App Store Connect).
#
# Usage:
#   TEAM_ID=XXXXXXXXXX KEY_ID=YYYYYYYYYY ISSUER_ID=zzzz-zzzz-zzzz \
#     ./scripts/upload_testflight.sh

set -euo pipefail

: "${TEAM_ID:?Set TEAM_ID to your Apple Developer Team ID (App Store Connect > Membership)}"
: "${KEY_ID:?Set KEY_ID to the App Store Connect API key's Key ID}"
: "${ISSUER_ID:?Set ISSUER_ID to the App Store Connect API key's Issuer ID}"

KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${KEY_ID}.p8"
if [ ! -f "$KEY_PATH" ]; then
  echo "error: API key not found at $KEY_PATH" >&2
  echo "Download it from App Store Connect (only downloadable once) and place it there." >&2
  exit 1
fi

cd "$(dirname "$0")/.."

BUILD_DIR="$(mktemp -d)"
ARCHIVE_PATH="$BUILD_DIR/PowerCore.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
EXPORT_OPTIONS="$BUILD_DIR/exportOptions.plist"

cat > "$EXPORT_OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>signingStyle</key>
	<string>automatic</string>
</dict>
</plist>
PLIST

echo "Archiving..."
xcodebuild archive \
  -project PowerCore.xcodeproj \
  -scheme PowerCore \
  -configuration Release \
  -archivePath "$ARCHIVE_PATH" \
  -destination "generic/platform=iOS" \
  DEVELOPMENT_TEAM="$TEAM_ID"

echo "Exporting IPA..."
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS"

IPA_PATH=$(find "$EXPORT_PATH" -name "*.ipa" -maxdepth 1 | head -1)
if [ -z "$IPA_PATH" ]; then
  echo "error: no .ipa found in $EXPORT_PATH" >&2
  exit 1
fi

echo "Uploading $IPA_PATH to App Store Connect..."
xcrun altool --upload-app \
  -f "$IPA_PATH" \
  -t ios \
  --apiKey "$KEY_ID" \
  --apiIssuer "$ISSUER_ID"

echo "Uploaded. Processing usually takes a few minutes in App Store Connect's TestFlight tab."
rm -rf "$BUILD_DIR"
