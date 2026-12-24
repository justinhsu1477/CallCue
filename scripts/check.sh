#!/bin/zsh
# Everything that must pass before work counts as done. The checks do not share build folders, so
# they run at the same time.
set -uo pipefail
cd "${0:A:h}/.."
logs=.build/check-logs
rm -rf "$logs"
mkdir -p "$logs"

# Compiles without signing, so it works on any Mac. Warnings fail the build.
check_app() {
    xcodebuild build -quiet -project CallCue.xcodeproj -scheme CallCue -configuration Debug \
        -destination 'generic/platform=macOS' -derivedDataPath .build/check-app \
        CODE_SIGNING_ALLOWED=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES
}

check_core_tests() {
    swift test --package-path Packages/CallCueCore --scratch-path .build/check-core \
        -Xswiftc -warnings-as-errors
}

check_format() {
    xcrun swift-format lint --strict --recursive Apps Packages
}

# CallCueCore must stay free of screens and hardware. Listing what is allowed also catches
# frameworks nobody thought to forbid.
check_core_imports() {
    local allowed='Foundation' core=Packages/CallCueCore/Sources imports bad
    local import='[[:space:]]*(@[^[:space:]]+[[:space:]]+)*([a-z]+[[:space:]]+)?import[[:space:]]+'
    local kind='((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?'
    imports=$(grep -rnE "^$import" --include='*.swift' "$core")
    # grep exits with 1 when it finds nothing, and with 2 when it could not search.
    (( $? <= 1 )) || return 1
    # Compares the module name itself, so a trailing comment cannot hide another import.
    bad=$(print -r -- "$imports" |
        grep -vE "^[^:]+:[0-9]+:$import$kind$allowed([.;[:space:]]|\$)" | grep .)
    [[ -z "$bad" ]] && return 0
    print -r -- "$bad"
    print "CallCueCore may import only: $allowed. Code that needs a screen, sound, speech or the"
    print "calendar belongs in Apps/. See docs/architecture.md."
    return 1
}

pids=()
names=(app core_tests format core_imports)
for name in $names; do
    "check_$name" >"$logs/$name.log" 2>&1 &
    pids+=($!)
done

failed=()
for name pid in ${names:^pids}; do
    if wait $pid; then
        print "PASS  $name"
    else
        print "FAIL  $name"
        failed+=$name
    fi
done

for name in $failed; do
    print "\n--- $name (full log: $logs/$name.log)"
    grep -E '(error|warning): |✘|license|only:|calendar belongs|\.swift:[0-9]+:.*import ' "$logs/$name.log" | head -40 ||
        tail -40 "$logs/$name.log"
done
if (( $#failed )); then
    print "\nNot done yet: fix the failures above and run scripts/check.sh again."
    exit 1
fi
print "All checks passed."
