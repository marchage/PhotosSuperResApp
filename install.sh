#!/usr/bin/env zsh
# Build and (re)install PhotosSuperResApp, then register the extension.
set -euo pipefail

APP_NAME="PhotosSuperResApp.app"
SCHEME="PhotosSuperResApp"
CONFIGURATION="Debug"
PROJECT_PATH="$(cd "$(dirname "$0")" && pwd)/PhotosSuperResApp.xcodeproj"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-$PWD/../DerivedData}"
PRODUCTS_DIR="$DERIVED_DATA_PATH/Build/Products/$CONFIGURATION"
BUILT_APP="$PRODUCTS_DIR/$APP_NAME"
INSTALL_PATH="$HOME/Applications"

echo "🚧 Building $SCHEME ($CONFIGURATION) to $DERIVED_DATA_PATH..."
if command -v xcpretty >/dev/null 2>&1; then
    xcrun xcodebuild -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA_PATH" \
        -destination 'platform=macOS' \
        -allowProvisioningUpdates \
        build | xcpretty
else
    echo "ℹ️  xcpretty not found; showing raw xcodebuild output. To install: gem install xcpretty"
    xcrun xcodebuild -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -derivedDataPath "$DERIVED_DATA_PATH" \
        -destination 'platform=macOS' \
        -allowProvisioningUpdates \
        build
fi

echo "ℹ️  If you see 'Your session has expired. Please log in.', open Xcode > Settings… > Accounts and sign in, then re-run this script."

if [[ ! -d "$BUILT_APP" ]]; then
    echo "🔎 Falling back to search in default DerivedData..."
    BUILT_APP=$(find "$HOME/Library/Developer/Xcode/DerivedData" -type d -name "$APP_NAME" 2>/dev/null | xargs ls -dt 2>/dev/null | head -1)
fi

if [[ -z "${BUILT_APP:-}" || ! -d "$BUILT_APP" ]]; then
    echo "❌ Could not find built app."
    exit 1
fi

echo "📦 Using: $BUILT_APP"
echo "🗑️  Removing old version from $INSTALL_PATH..."
rm -rf "$INSTALL_PATH/$APP_NAME" || true

echo "📋 Copying to $INSTALL_PATH..."
cp -R "$BUILT_APP" "$INSTALL_PATH/"

echo "🔌 Registering extension via pluginkit..."
if ! command -v pluginkit >/dev/null 2>&1; then
    echo "❌ pluginkit not available. Xcode tools may be missing."
    exit 1
fi

# Attempt to remove any previously registered SuperRes extension(s) to avoid caching weirdness
echo "🧹 Cleaning previous SuperRes registrations (best-effort)..."
pluginkit -m -A | grep -i "superres" | awk '{print $1}' | while read -r PLUG; do
    [[ -n "$PLUG" ]] && pluginkit -r "$PLUG" || true
done || true

# Add (register) the new one by pointing to the host app bundle
pluginkit -a "$INSTALL_PATH/$APP_NAME"

echo "🧯 Quitting Photos if running..."
osascript -e 'try
    tell application "Photos" to quit
end try' >/dev/null 2>&1 || true

if [[ -z "${NO_AUTO_LAUNCH:-}" || "${NO_AUTO_LAUNCH}" == "0" || "${NO_AUTO_LAUNCH}" == "false" ]]; then
    echo "🚀 Launching Photos..."
    open -a Photos || echo "⚠️ Could not launch Photos automatically."
else
    echo "🚀 Skipping auto-launch of Photos (NO_AUTO_LAUNCH set)."
fi

echo "✅ Installed. Extension should be fresh in Photos."
echo "ℹ️  Tip: If Photos still shows stale UI, bump the extension CFBundleVersion each build (Run Script phase) or re-run this script. Set NO_AUTO_LAUNCH=1 to disable auto-launch."
