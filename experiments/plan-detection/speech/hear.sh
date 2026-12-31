#!/bin/zsh
# Speak a file of invented calls and write the words that speech recognition heard, in the same form.
# Usage: ./speech/hear.sh <calls.json> <heard.json> [id,id,...]
set -euo pipefail
if (( $# < 2 )); then
    echo "Usage: $0 <calls.json> <heard.json> [id,id,...]" >&2
    exit 2
fi
here=${0:A:h}
root=$here/../../..
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The spoken lines are temporary files too, so they go with the rest even after an error.
export TMPDIR=$work/

# The app's own files, never copies.
swiftc -O -swift-version 6 -parse-as-library -module-name CallCueCore \
    -emit-library -static -emit-module -emit-module-path "$work/CallCueCore.swiftmodule" \
    -o "$work/libCallCueCore.a" "$root"/Packages/CallCueCore/Sources/CallCueCore/*.swift
swiftc -O -swift-version 6 -parse-as-library -I "$work" -L "$work" -lCallCueCore \
    -o "$work/hear" "$root"/Apps/Mac/Listening/{CapturedAudio,SpeechPipeline}.swift "$here"/*.swift
"$work/hear" "$@"
