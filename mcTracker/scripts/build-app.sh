#!/usr/bin/env bash
#
# Build WorkFlow.app from the SPM-produced executable.
#
# Usage:
#   scripts/build-app.sh                       # ad-hoc signed dev build
#   scripts/build-app.sh --reset-tcc           # ad-hoc + clear stale AX grants
#   scripts/build-app.sh --sign-with "Apple Development: Your Name (TEAM)"
#                                              # signs with your Developer ID;
#                                              # TCC remembers across rebuilds.
#   scripts/build-app.sh --sign-with "..." --hardened
#                                              # adds --options runtime (required
#                                              # for notarisation)
#
# Output: build/WorkFlow.app
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

CONFIG="${CONFIG:-release}"
BIN_PATH=".build/$CONFIG/WorkFlow"
APP_PATH="build/WorkFlow.app"
BUNDLE_ID="com.workflow.app"

RESET_TCC=false
SIGN_IDENTITY="-"                    # default = ad-hoc
HARDENED=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --reset-tcc)  RESET_TCC=true; shift ;;
        --sign-with)  SIGN_IDENTITY="$2"; shift 2 ;;
        --hardened)   HARDENED=true; shift ;;
        --help|-h)
            sed -n '2,18p' "$0"
            exit 0 ;;
        *) echo "Unknown arg: $1"; exit 1 ;;
    esac
done

echo "==> swift build -c $CONFIG --product WorkFlow"
swift build -c "$CONFIG" --product WorkFlow

echo "==> Packaging $APP_PATH"
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"

cp "$BIN_PATH" "$APP_PATH/Contents/MacOS/WorkFlow"

# Materialise Info.plist with Xcode-style placeholders resolved.
sed -e 's|\$(EXECUTABLE_NAME)|WorkFlow|g' \
    -e "s|\\\$(PRODUCT_BUNDLE_IDENTIFIER)|$BUNDLE_ID|g" \
    -e 's|\$(PRODUCT_NAME)|WorkFlow|g' \
    WorkFlow/Info.plist > "$APP_PATH/Contents/Info.plist"

# Build codesign args.
CODESIGN_ARGS=(--force --deep
               --entitlements WorkFlow/WorkFlow.entitlements
               --sign "$SIGN_IDENTITY")

if [ "$HARDENED" = true ] || [ "$SIGN_IDENTITY" != "-" ]; then
    CODESIGN_ARGS+=(--options runtime)
fi

echo "==> codesign with identity: $SIGN_IDENTITY"
codesign "${CODESIGN_ARGS[@]}" "$APP_PATH"

if [ "$RESET_TCC" = true ]; then
    echo "==> tccutil reset Accessibility $BUNDLE_ID"
    killall WorkFlow 2>/dev/null || true
    tccutil reset Accessibility "$BUNDLE_ID" || true
fi

echo
echo "Built: $APP_PATH"
echo
echo "Launch:        open '$APP_PATH'"
echo "Stop:          killall WorkFlow"
echo "Logs:          log stream --predicate 'subsystem == \"com.workflow.app\"' --info --debug"
echo "DB:            ~/Library/Application Support/WorkFlow/workflow.sqlite"
echo "Reset TCC:     $0 --reset-tcc"
echo "Stable sign:   $0 --sign-with \"Apple Development: Your Name (TEAM)\""
