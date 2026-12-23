#!/bin/zsh
# Synthesize the lines in lines.txt, transcribe them on-device and ask Apple's local model for a plan.
set -e
src=${0:A:h}; work=$(mktemp -d)
i=0; while IFS= read -r l; do i=$((i+1)); say -v Meijia -o $work/c$i.aiff "$l"; done < $src/lines.txt
swiftc -parse-as-library $src/detect.swift -o $work/detect
cd $work && ./detect
