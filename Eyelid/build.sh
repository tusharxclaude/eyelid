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

# SwiftPM leaves the framework next to the binary. Eyelid isn't sandboxed, so
# it doesn't need Sparkle's XPC services.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$("${BUILD[@]}" --show-bin-path)/Sparkle.framework" "$SPARKLE"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"
cp .build/checkouts/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE.txt"

# macOS ties the Input Monitoring grant to the signature. An ad-hoc one (`-`)
# is only the binary's own hash, so the grant is lost on every rebuild (see
# docs/adr/0003 and issue #3). A certificate, even a self-signed one, keeps it.
#
# EYELID_SIGN_IDENTITY is the release certificate, set by release.yml. Only
# builds signed with it update themselves. Other builds use a certificate from
# the keychain if there is one. The `|| true` keeps grep's exit 1 on "no
# match" from ending the script before the ad-hoc fallback.
if [ -n "${EYELID_SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$EYELID_SIGN_IDENTITY"
    if [ -z "$(plutil -extract SUPublicEDKey raw "$APP/Contents/Info.plist")" ]; then
        echo "SUPublicEDKey is empty. Run scripts/setup-release-signing.sh first." >&2
        exit 1
    fi
else
    plutil -remove SUFeedURL "$APP/Contents/Info.plist"
    plutil -remove SUPublicEDKey "$APP/Contents/Info.plist"
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | { grep -o '"Developer ID Application:[^"]*"\|"Apple Development:[^"]*"' || true; } \
        | head -1 | tr -d '"')"
fi

if [ -z "$SIGN_IDENTITY" ]; then
    echo "No signing certificate found, using ad-hoc signing. Input Monitoring will need"
    echo "granting again after each rebuild (if switching it back on doesn't work, delete"
    echo "the old entry in System Settings > Privacy & Security > Input Monitoring first)."
    SIGN_IDENTITY="-"
else
    echo "Signing with: $SIGN_IDENTITY"
fi

# Inside out, as each signature seals what it contains.
for item in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE" "$APP"; do
    codesign --force --sign "$SIGN_IDENTITY" "$item"
done
codesign --verify --deep --strict "$APP"

echo "Built $APP"
echo "First launch: System Settings > Privacy & Security > Input Monitoring > enable Eyelid"
