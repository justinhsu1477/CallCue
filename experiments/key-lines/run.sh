#!/bin/zsh
# Score the lines that the app picks out of invented calls.
# Usage: ./run.sh [calls.json] [options]. The options are listed in README.md.
set -euo pipefail
here=${0:A:h}
root=$here/../..
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The app's own files, never copies, so that the score is about the code that ships.
swiftc -O -swift-version 6 -parse-as-library -module-name CallCueCore \
    -emit-library -static -emit-module -emit-module-path "$work/CallCueCore.swiftmodule" \
    -o "$work/libCallCueCore.a" "$root"/Packages/CallCueCore/Sources/CallCueCore/*.swift
swiftc -O -swift-version 6 -parse-as-library -I "$work" -L "$work" -lCallCueCore \
    -o "$work/score" "$root"/Apps/Mac/{LocalModel,LinePicking}/*.swift "$here"/score.swift
(( $# )) && [[ $1 != --* ]] || set -- "$here/calls.json" "$@"
"$work/score" "$@"
