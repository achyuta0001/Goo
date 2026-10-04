#!/bin/bash
# Assembles Goo.app around the SwiftPM executable.
#
# The bundle is not cosmetic: macOS attributes microphone, speech, screen
# recording, and accessibility grants to a signed bundle identifier, so a bare
# executable would be re-prompted, or silently denied, on every launch.
#
# The signing identity matters just as much. An ad-hoc signature ties the grants
# to the exact bytes of the binary, so every rebuild looks like a brand new app
# and silently loses its permissions. A real certificate keeps them.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP="$ROOT/build/Goo.app"

echo "==> Building ($CONFIG)"
EDITION_FLAGS=()
swift build -c "$CONFIG" --package-path "$ROOT" "${EDITION_FLAGS[@]+"${EDITION_FLAGS[@]}"}"
BIN="$(swift build -c "$CONFIG" --package-path "$ROOT" "${EDITION_FLAGS[@]+"${EDITION_FLAGS[@]}"}" --show-bin-path)/Goo"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Goo"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                 <string>Goo</string>
    <key>CFBundleDisplayName</key>          <string>Goo</string>
    <key>CFBundleIdentifier</key>           <string>com.goo.assistant</string>
    <key>CFBundleExecutable</key>           <string>Goo</string>
    <key>CFBundleIconFile</key>             <string>Goo</string>
    <key>CFBundleIconName</key>             <string>Goo</string>
    <key>CFBundlePackageType</key>          <string>APPL</string>
    <key>CFBundleShortVersionString</key>   <string>0.2.0</string>
    <key>CFBundleVersion</key>              <string>2</string>
    <key>LSMinimumSystemVersion</key>       <string>14.0</string>
    <key>LSUIElement</key>                  <true/>
    <key>NSHighResolutionCapable</key>      <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Goo listens while you hold the hotkey so you can talk to it.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Goo turns what you say into text on this Mac, without sending audio anywhere.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Goo looks at your screen so it can answer about what you are doing.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Goo types dictated text into the app you are using.</string>
</dict>
</plist>
PLIST

# The neural worker ships with the app so it stays in step with the Swift side.
cp "$ROOT/Resources/kokoro_server.py" "$APP/Contents/Resources/kokoro_server.py"
# And its installer, so the setup window can offer it without the repository.
cp "$ROOT/Scripts/install-tts.sh" "$APP/Contents/Resources/install-tts.sh"
chmod 755 "$APP/Contents/Resources/install-tts.sh"

# The icon is assembled here rather than committed as a binary: the PNGs are the
# source of truth, and iconutil ships with macOS. Every slot is a real render at
# that size, so the small ones stay crisp instead of being downsampled mush.
ICONSET="$(mktemp -d)/Goo.iconset"
mkdir -p "$ICONSET"
for pair in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" \
            "128 128x128" "256 128x128@2x" "256 256x256" "512 256x256@2x" \
            "512 512x512" "1024 512x512@2x"; do
    set -- $pair
    cp "$ROOT/Resources/logo/goo-logo-$1.png" "$ICONSET/icon_$2.png"
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Goo.icns"
rm -rf "$(dirname "$ICONSET")"

# macOS 26 and later draw the layered Icon Composer icon instead: ring
# and dot as glass over the background, so Dark, Clear and Tinted all work.
# It lives in Assets.car under CFBundleIconName. actool also writes a flat
# Goo.icns, which is thrown away: the hand-drawn one above stays the fallback
# for macOS 14–15, because its small sizes are drawn rather than resampled.
if xcrun --find actool >/dev/null 2>&1; then
    ICONOUT="$(mktemp -d)"
    # A failed compile falls back to the flat icon rather than stopping the
    # build under `set -e`.
    if xcrun actool "$ROOT/Resources/Goo.icon" --compile "$ICONOUT" \
        --output-partial-info-plist "$ICONOUT/partial.plist" --app-icon Goo \
        --include-all-app-icons --target-device mac --platform macosx \
        --minimum-deployment-target 14.0 --errors >/dev/null \
        && [ -f "$ICONOUT/Assets.car" ]; then
        cp "$ICONOUT/Assets.car" "$APP/Contents/Resources/Assets.car"
    else
        echo "actool could not compile Goo.icon: only the flat icon is bundled" >&2
        rm -f "$APP/Contents/Resources/Assets.car"
    fi
    rm -rf "$ICONOUT"
else
    echo "actool not found (needs Xcode): only the flat icon is bundled" >&2
fi

printf 'APPL????' > "$APP/Contents/PkgInfo"

# Prefer a real certificate over ad-hoc, so the permission grants persist.
if [ -z "${CODESIGN_IDENTITY:-}" ]; then
    CODESIGN_IDENTITY="$(security find-identity -v -p codesigning \
        | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
fi

if [ -n "$CODESIGN_IDENTITY" ]; then
    echo "==> Signing with: $CODESIGN_IDENTITY"
    codesign --force --deep --options runtime \
        --entitlements "$ROOT/Scripts/Goo.entitlements" \
        --sign "$CODESIGN_IDENTITY" --identifier com.goo.assistant "$APP"
else
    echo "==> No certificate found; falling back to ad-hoc."
    echo "    Permissions will reset on every rebuild. Open Xcode once and sign"
    echo "    in with your Apple ID to get a free development certificate."
    codesign --force --deep --sign - --identifier com.goo.assistant "$APP"
fi

codesign --verify --verbose=1 "$APP" 2>&1 | tail -2
echo "==> Built $APP"

# Installing gives the app a stable home; TCC keys its grants to the path as
# well as the signature.
if [ "${INSTALL:-0}" = "1" ]; then
    echo "==> Installing to /Applications/Goo.app"
    pkill -f "Goo.app/Contents/MacOS/Goo" 2>/dev/null || true
    sleep 1
    rm -rf "/Applications/Goo.app"
    cp -R "$APP" "/Applications/Goo.app"
    echo "==> Installed"

    # Always bring it back up. Installing stops the running copy, and a menu-bar
    # assistant that is quietly not running looks exactly like one that is
    # broken: the hotkey does nothing and nothing is written down.
    open -a "/Applications/Goo.app"
    sleep 2
    if pgrep -f "/Applications/Goo.app/Contents/MacOS/Goo" >/dev/null; then
        echo "==> Running"
    else
        echo "==> WARNING: did not come back up"
    fi
fi
