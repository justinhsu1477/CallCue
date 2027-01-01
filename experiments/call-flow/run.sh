#!/bin/zsh
# Plays pretend LINE calls to the app's real call code, in fast time. Needs no call, no microphone, no
# permission, no signing and no running CallCue. README.md says what it finds and what it cannot see.
# Usage: ./run.sh                       every story in stories.txt, and 40 random calls
#        ./run.sh random <n> [<first>]  other random calls
#        ./run.sh story <text>          one story, moment by moment: a part of its name, or your steps
#        ./run.sh compare <commit>      what happens now and did not happen then, in 100 random calls too
#        ./run.sh pages                 a picture of every page
set -euo pipefail
cd "${0:A:h}/../.."
. scripts/one-build-at-a-time.sh
# The entries of pretend calls would push those of real calls out of the system log.
export OS_ACTIVITY_MODE=disable
here=experiments/call-flow
work=.build/call-flow
replay=($work/.build/release/Replay $here/stories.txt)

# Puts the replay together from the app in a folder, and leaves out only what touches the hardware:
# the two captures.
build() {
    local sync=(rsync -a --delete --checksum --exclude .build)
    mkdir -p $work/Sources/Replay/App
    $sync --exclude App $here/{Package.swift,Sources} $work/
    $sync "$1/Packages/CallCueCore" $work/
    $sync --exclude ProcessTapCapture.swift --exclude MicrophoneCapture.swift \
        "$1"/Apps/Mac/{Listening,Suggestions,Summary,UI} $work/Sources/Replay/App/
    swift build --package-path $work -c release --no-color-diagnostics >$work/build.log 2>&1 || {
        # Names the real files, because the copies are written again every time.
        sed -nE "s|^$PWD/$work/Sources/Replay/App|Apps/Mac|; s|^$PWD/$work/CallCueCore|Packages/CallCueCore|;
            s|^$PWD/$work|$here|; /: error: /p" $work/build.log | sort -u
        print "It does not build. The whole log is $work/build.log."
        exit 2
    }
}

# Plays all of $names, each in a program of its own, and keeps what they say in a folder.
play() {
    rm -rf $1
    mkdir -p $1
    print -rN -- $names | xargs -0 -n 1 -P 8 \
        sh -c 'exec >"$3/$4.txt" 2>&1; "$1" "$2" "$4" "$3" || true' sh $replay $1
}

# What happened in a replay, without the lines about a broken promise, except for what was wrong.
happened() { sed -n '/^RED/{n;n;s/^ */        /;p;q;}; /./p' "$1"; }

# The sentence of the document that a replay went against.
broken_promise() { grep -A 3 '^RED' | sed -n 4p; }

# Leaves out the steps that do not matter: without them the same promise is broken. First many at a
# time, then single ones. Their seconds go to the step before, so that the others keep their time.
shorten() {
    local steps=(${(s:, :)1}) fewer i size seconds
    for (( size = $#steps / 2; size > 0; size /= 2 )); do
        for (( i = 2; i <= $#steps; )); do
            seconds=$(( ${(j:+:)${steps[i-1,i+size-1]##* }} ))
            fewer=($steps[1,i-2] "${steps[i-1]% *} $(printf %g $seconds)" $steps[i+size,-1])
            if [[ $($replay "${(j:, :)fewer}" | broken_promise) == $2 ]]; then
                steps=($fewer)
            else
                (( i += size ))
            fi
        done
    done
    print "${(j:, :)steps}"
}

# Red is what did not reach its end. Of several that broke the same promise it shows only the first.
report() {
    local name said promise red=() shown=()
    for name in $names; do
        said=$(<"$1/$name.txt") || true
        [[ ${said##*$'\n'} != *'  the end, with '* ]] || continue
        red+=$name
        promise=$(broken_promise <<<$said || true)
        (( ! $shown[(Ie)$promise] )) || continue
        shown+=$promise
        said=$(tail -18 <<<$said)
        if [[ -z $promise ]]; then
            said+=$'\n\n'"RED  $name"$'\n     It crashed, or it hung.'
        elif [[ $name == random* ]]; then
            said="${said%%Steps so far:*}Enough to show it: $(shorten "${said##*far: }" $promise)"
        fi
        print -r -- $'\n'$said
    done
    print
    { grep -h 'KNOWN PROBLEM' $1/*.txt || true; } | cut -c 9- | sort | uniq -c
    print "${#names} replays, ${#red} red${red:+: }${(j:; :)red}"
    (( ! $#red ))
}

build .
names=(${(f)"$($replay list)"} "random "{1..40})
case ${1:-} in
    '') play $work/replays; report $work/replays ;;
    random)
        (( ${2:-0} > 0 && ${3:-1} > 0 )) || { print "random <n> [<first>]: both numbers start at 1."; exit 2; }
        names=("random "{${3:-1}..$(( ${3:-1} + $2 - 1 ))})
        play $work/replays; report $work/replays ;;
    story) $replay "$2" || { (( $? == 1 )) || print "RED  It crashed, or it hung."; exit 1; } ;;
    compare)
        names+=("random "{41..100})
        play $work/replays
        rm -rf $work/then
        mkdir -p $work/then
        git archive "$2" Apps Packages | tar -x -C $work/then
        build $work/then
        play $work/replays-then
        # The first thing in each replay that is not the same. Of a red one only what happened counts.
        for name in $names; do
            paste <(happened $work/replays-then/$name.txt) <(happened $work/replays/$name.txt) |
                awk -F '\t' -v name="$name" '$1 != $2 {
                    split($2 ~ /^ *[0-9]/ ? $2 : $1, time, "  +[^0-9 ]")
                    print substr($1, 9) "\t" substr($2, 9) "\t" name ", " (time[1] + 0) " s"; exit }'
        done | sort | awk -F '\t' '
            function show() { if (n) print n " × then: " then "\n    now:  " now "\n    as in " where }
            $1 != then || $2 != now { show(); n = 0; then = $1; now = $2; where = $3 }
            { n++ }
            END { show(); print NR " of '$#names' replays went another way." }' ;;
    pages)
        names=(${(f)"$($replay list pictures)"})
        play $work/pages
        print "The pictures are in $PWD/$work/pages."
        report $work/pages ;;
    *) grep -A 4 '^# Usage' $here/run.sh; exit 2 ;;
esac
