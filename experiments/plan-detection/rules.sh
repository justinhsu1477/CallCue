#!/bin/zsh
# Checks the rules that turn words into a day and a time, without asking the model: the right answers
# are in the files of calls.
# Usage: ./rules.sh [--rules <commit>] [--all] [--mixed] [<calls.json> ...]
set -euo pipefail
here=${0:A:h}
root=$here/../..
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ "${1:-}" == --rules ]]; then
    git -C "$root" archive "$2" Packages/CallCueCore/Sources | tar -x -C "$work"
    root=$work
    shift 2
fi
for word in "$@"; do
    [[ "$word" != --* || "$word" == --(all|mixed) ]] && continue
    echo "$word? Only --all and --mixed, and --rules <commit> before everything else." >&2
    exit 2
done
[[ "$*" == *.json* ]] || set -- "$@" "$here"/{practice,holdout,moves,everyday,wordings,fresh*}.json

swiftc -swift-version 6 -parse-as-library -module-name CallCueCore \
    -emit-library -static -emit-module -emit-module-path "$work/CallCueCore.swiftmodule" \
    -o "$work/libCallCueCore.a" "$root"/Packages/CallCueCore/Sources/CallCueCore/*.swift
swiftc -swift-version 6 -parse-as-library -I "$work" -L "$work" -lCallCueCore \
    -o "$work/rules" "$here"/Exam.swift "$here"/rules/*.swift
"$work/rules" "$@"
