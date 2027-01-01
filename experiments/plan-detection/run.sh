#!/bin/zsh
# Score the app's own plan detection on a file of invented calls.
# Usage: ./run.sh <calls.json> [options]. The options are listed in README.md.
set -euo pipefail
if (( $# == 0 )); then
    echo "Usage: $0 <calls.json> [--all] [--only <id>] [--answers <file>] [--remember <file>]" >&2
    exit 2
fi
here=${0:A:h}
root=$here/../..
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The app's own files, never copies, so that the score is about the code that ships.
swiftc -O -swift-version 6 -parse-as-library -module-name CallCueCore \
    -emit-library -static -emit-module -emit-module-path "$work/CallCueCore.swiftmodule" \
    -o "$work/libCallCueCore.a" "$root"/Packages/CallCueCore/Sources/CallCueCore/*.swift
swiftc -O -swift-version 6 -parse-as-library -I "$work" -L "$work" -lCallCueCore \
    -o "$work/score" "$root"/Apps/Mac/{LocalModel,PlanDetection}/*.swift "$here"/*.swift
# An answer that --remember kept counts only for the same prompts and the same model.
export PROMPTS=$(cat "$root"/Apps/Mac/{LocalModel,PlanDetection}/*.swift | shasum; sw_vers -buildVersion)
"$work/score" "$@"
