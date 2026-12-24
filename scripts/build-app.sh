#!/bin/zsh
# Build CallCue as a signed app. macOS ties permissions to the signature, so an unsigned build may
# never show the permission prompts.
set -euo pipefail
cd "${0:A:h}/.."

identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
if [[ -z "$identity" ]]; then
    echo "No Apple Development certificate. Add your Apple ID in Xcode > Settings > Accounts." >&2
    exit 1
fi

app=.build/CallCue.app
log=.build/build-app.log
rm -rf "$app"
mkdir -p .build
if ! xcodebuild build -project CallCue.xcodeproj -scheme CallCue -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath .build/release-app \
    CODE_SIGN_IDENTITY="$identity" >"$log" 2>&1; then
    if grep -qE 'errSecInternalComponent|Command CodeSign failed' "$log"; then
        echo "Signing failed. Run this script once from Terminal and choose Always Allow when macOS" >&2
        echo "asks to use the signing key." >&2
    else
        grep -E 'error:' "$log" >&2 || tail -40 "$log" >&2
    fi
    echo "Full log: $log" >&2
    exit 1
fi
ditto .build/release-app/Build/Products/Release/CallCue.app "$app"
codesign --verify --strict "$app"
echo "Built $app. Start it with: open $app"
