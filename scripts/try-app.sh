#!/bin/zsh
# Opens the unsigned app that check.sh built, after quitting the copy that it opened before. Given
# arguments, it waits for the app to end and prints what the app wrote.
# Usage: try-app.sh [<argument for the app> ...]    for example: try-app.sh --sample-test
set -euo pipefail
cd "${0:A:h}/.."
app=$PWD/.build/check-app/Build/Products/Debug/CallCue.app
if [[ ! -d "$app" ]]; then
    print "No app yet. Run scripts/check.sh first." >&2
    exit 1
fi

# Only one copy can run. A second one would bring the old one to the front and end. The signed app
# of this worktree is not for this script to quit either: it may be listening to a call.
running=($(pgrep -x CallCue || true))
for pid in $running; do
    copy=$(ps -o comm= -p $pid)
    if [[ "$copy" != "$app"/* ]]; then
        print "CallCue is running and may be listening. Only whoever opened it may quit it:" >&2
        print "    ${(D)copy%/Contents/*}" >&2
        exit 1
    fi
done
# A signal, because asking an app to quit needs a permission. The new copy has to find the old one gone.
for pid in $running; do
    kill $pid
    repeat 100; do
        kill -0 $pid 2>/dev/null || continue 2
        sleep 0.1
    done
    print "The copy that was opened before did not end within 10 seconds: process $pid." >&2
    exit 1
done

if (( $# )); then
    output=$PWD/.build/try-app.log
    rm -f "$output"
    open -n -W --stdout "$output" --stderr "$output" "$app" --args "$@"
    cat "$output"
else
    open -n "$app"
fi
