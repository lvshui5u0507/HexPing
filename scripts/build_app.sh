#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXEC_NAME="AgentPingWheel"
APP_DISPLAY_NAME="HexPing"
BUILD_DIR="$ROOT_DIR/.build/release"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_DISPLAY_NAME.app"

echo "Building $APP_DISPLAY_NAME (release)..."
cd "$ROOT_DIR"
CACHE_ROOT="${TMPDIR:-/tmp}/apw-cache"
mkdir -p "$CACHE_ROOT/clang" "$CACHE_ROOT/spm"
CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang" swift build -c release --cache-path "$CACHE_ROOT/spm" --disable-sandbox -Xswiftc -module-cache-path -Xswiftc "$CACHE_ROOT/clang"

echo "Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE" "$DIST_DIR/AgentPingWheel.app"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$EXEC_NAME" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

if [ -d "$ROOT_DIR/Resources/Icons" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/Icons"
    cp "$ROOT_DIR/Resources/Icons/"*.png "$APP_BUNDLE/Contents/Resources/Icons/"
fi

if [ -d "$ROOT_DIR/Resources/Sounds" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/Sounds"
    cp "$ROOT_DIR/Resources/Sounds/"*.wav "$APP_BUNDLE/Contents/Resources/Sounds/"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>AgentPingWheel</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.AgentPingWheel</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>HexPing</string>
    <key>CFBundleDisplayName</key>
    <string>HexPing</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Prefer a stable local code-signing identity so macOS TCC permissions persist across rebuilds
SIGN_IDENTITY=""
if security find-identity -v -p codesigning 2>/dev/null | grep -q '"HexPing Dev"'; then
    SIGN_IDENTITY="HexPing Dev"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q '"AgentPingWheel Dev"'; then
    SIGN_IDENTITY="AgentPingWheel Dev"
else
    DEV_CERT="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}')"
    if [ -n "$DEV_CERT" ]; then
        SIGN_IDENTITY="$DEV_CERT"
    fi
fi

if [ -n "$SIGN_IDENTITY" ]; then
    echo "Signing with stable certificate: $SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
    echo "Signing ad-hoc (tip: create a trusted 'AgentPingWheel Dev' or 'HexPing Dev' Code Signing cert in Keychain Access)"
    codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "Done! App bundle ready at: $APP_BUNDLE"
