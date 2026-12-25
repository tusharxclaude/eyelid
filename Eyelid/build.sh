#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

# macOS picks the look of an app by the SDK recorded in its binary, and Swift
# 6.4 records the deployment target (13.0) instead. Without the real version
# the app gets the look from before macOS 26, with no Liquid Glass.
MIN_OS="$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)"
SDK="$(xcrun --sdk macosx --show-sdk-version)"
if [ "${SDK%%.*}" -lt 26 ]; then
    echo "Building Eyelid needs Xcode 26 or later (found the macOS $SDK SDK)." >&2
    exit 1
fi
BUILD=(swift build -c release --arch arm64 --arch x86_64)
"${BUILD[@]}"
# Stamped afterwards rather than with linker flags, which Xcode versions
# disagree on how to pass. This breaks the linker's signature; codesign below
# replaces it.
BINARY=.build/Eyelid-stamped
vtool -set-build-version macos "$MIN_OS" "$SDK" -replace \
    -output "$BINARY" "$("${BUILD[@]}" --show-bin-path)/Eyelid"

for arch in arm64 x86_64; do
    if ! vtool -arch "$arch" -show-build "$BINARY" | grep -q "sdk $SDK"; then
        echo "The $arch binary was not stamped with the macOS $SDK SDK." >&2
        exit 1
    fi
done

APP=Eyelid.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Eyelid"
chmod +x "$APP/Contents/MacOS/Eyelid"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Writes Assets.car with the layered icon, its flattened sizes for macOS 13 to
# 15, and AppIcon.icns. Full paths, because actool runs in a background
# service that can still be in another folder.
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" \
    --app-icon AppIcon --platform macosx --minimum-deployment-target "$MIN_OS" \
    --output-partial-info-plist "$PWD/.build/icon.plist" \
    --errors --warnings --output-format human-readable-text
if [ ! -f "$APP/Contents/Resources/Assets.car" ]; then
    echo "actool did not produce the app icon." >&2
    exit 1
fi

# Prefer a real signing identity over ad-hoc (`-sign -`): ad-hoc signatures
# are derived from the binary's own hash, so they change on every rebuild
# and macOS silently drops any previously-granted Input Monitoring
# permission (see docs/adr/0003 and issue #3). A Developer ID or even a
# free "Apple Development" identity has a stable Team ID, so the grant
# survives rebuilds/updates. Falls back to ad-hoc if neither is installed
# (e.g. on CI), matching the previous behavior.
# The `|| true` on the grep stage matters: under `set -eo pipefail`, grep's
# exit 1 on "no match" (the normal case on CI, which has no identity
# installed) would otherwise kill the script before it reaches the ad-hoc
# fallback below.
SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | { grep -o '"Developer ID Application:[^"]*"\|"Apple Development:[^"]*"' || true; } \
    | head -1 | tr -d '"')"

if [ -z "$SIGN_IDENTITY" ]; then
    echo "No Developer ID / Apple Development signing identity found — using ad-hoc signing."
    echo "Ad-hoc signatures change on every rebuild, so Input Monitoring permission will"
    echo "need re-granting after each update (delete the old entry in System Settings >"
    echo "Privacy & Security > Input Monitoring first if re-enabling it doesn't work)."
    SIGN_IDENTITY="-"
else
    echo "Signing with: $SIGN_IDENTITY"
fi

codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"

echo "Built $APP"
echo "First launch: System Settings > Privacy & Security > Input Monitoring > enable Eyelid"
