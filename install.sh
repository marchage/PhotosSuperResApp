#!/bin/bash
# Auto-install PhotosSuperResApp after building

APP_NAME="PhotosSuperResApp.app"
DERIVED_DATA_PATH="$HOME/Library/Developer/Xcode/DerivedData"
INSTALL_PATH="$HOME/Applications"

# Find the most recently built app
BUILT_APP=$(find "$DERIVED_DATA_PATH" -name "$APP_NAME" -type d | xargs ls -dt | head -1)

if [ -z "$BUILT_APP" ]; then
    echo "❌ Could not find built app in DerivedData"
    exit 1
fi

echo "📦 Found: $BUILT_APP"
echo "🗑️  Removing old version..."
rm -rf "$INSTALL_PATH/$APP_NAME"

echo "📋 Copying to $INSTALL_PATH..."
cp -R "$BUILT_APP" "$INSTALL_PATH/"

echo "🔌 Registering extension..."
pluginkit -a "$INSTALL_PATH/$APP_NAME"

echo "✅ Done! Quit and relaunch Photos to use the updated extension."
