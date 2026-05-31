#!/usr/bin/env bash
#
# Pack build/WorkFlow.app into a distributable, drag-to-/Applications DMG.
# Run after `scripts/build-app.sh --sign-with "..."` so the .app inside is
# already signed.
#
# Usage:
#   scripts/make-dmg.sh                        # produces build/WorkFlow.dmg
#   scripts/make-dmg.sh --notarize "PROFILE"   # also submits to Apple notary
#                                              # (requires `xcrun notarytool
#                                              # store-credentials PROFILE` first)
#
# Notarisation prereqs (one-time setup, then forget):
#   1. Sign up for the Apple Developer Program ($99/yr).
#   2. Create an app-specific password at https://appleid.apple.com → Security.
#   3. xcrun notarytool store-credentials workflow-notary \
#          --apple-id you@example.com \
#          --team-id YOURTEAMID \
#          --password YOUR-APP-SPECIFIC-PASSWORD
#   4. Then run:  scripts/make-dmg.sh --notarize workflow-notary
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

APP_PATH="build/WorkFlow.app"
DMG_PATH="build/WorkFlow.dmg"
STAGING_DIR="build/dmg-staging"
VOLUME_NAME="WorkFlow"

NOTARY_PROFILE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --notarize) NOTARY_PROFILE="$2"; shift 2 ;;
        --help|-h) sed -n '2,22p' "$0"; exit 0 ;;
        *) echo "Unknown arg: $1"; exit 1 ;;
    esac
done

if [ ! -d "$APP_PATH" ]; then
    echo "✗ $APP_PATH not found. Run scripts/build-app.sh first."
    exit 1
fi

echo "==> Verifying signature on $APP_PATH"
codesign --verify --deep --strict "$APP_PATH" || {
    echo "✗ Signature verification failed. Re-run scripts/build-app.sh."
    exit 1
}

echo "==> Staging DMG contents in $STAGING_DIR"
rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"
cp -R "$APP_PATH" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Building $DMG_PATH"
hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"

if [ -n "$NOTARY_PROFILE" ]; then
    echo "==> Submitting to Apple notary (this can take a few minutes)"
    xcrun notarytool submit "$DMG_PATH" \
        --keychain-profile "$NOTARY_PROFILE" \
        --wait

    echo "==> Stapling notarisation ticket"
    xcrun stapler staple "$DMG_PATH"
    echo "==> Stapled. Verifying:"
    spctl -a -t open --context context:primary-signature -v "$DMG_PATH" || true
fi

echo
echo "DMG ready: $DMG_PATH"
echo "Distribute by uploading the DMG; recipients drag WorkFlow.app to Applications."
