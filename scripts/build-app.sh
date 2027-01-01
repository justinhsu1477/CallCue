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

. scripts/one-build-at-a-time.sh
app=.build/CallCue.app
log=.build/build-app.log
product=.build/release-app/Build/Products/Release/CallCue.app
# A build stopped while signing leaves a temporary file in the product, and signing then fails.
rm -rf "$app" "$product"
if ! xcodebuild build -project CallCue.xcodeproj -scheme CallCue -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath .build/release-app \
    CODE_SIGN_IDENTITY="$identity" >"$log" 2>&1; then
    # codesign does not write "error:", so its output is shown from its command to the failure.
    if grep -q 'Command CodeSign failed' "$log"; then
        awk '/\/usr\/bin\/codesign / { show = 1; next }
            /Command CodeSign failed/ { show = 0 }
            show && NF' "$log" >&2
    else
        grep -E 'error:' "$log" >&2 || tail -40 "$log" >&2
    fi
    if grep -qE 'errSecInternalComponent|User interaction is not allowed' "$log"; then
        echo "macOS did not allow the use of the signing key. Run this script once from Terminal. When" >&2
        echo "macOS asks, type the password and click Always Allow (永遠允許) with the mouse. Allow (允許)" >&2
        echo "counts only once." >&2
    fi
    echo "Full log: $log" >&2
    exit 1
fi
ditto "$product" "$app"
codesign --verify --strict "$app"
echo "Built $app. Start it with: open $app"
