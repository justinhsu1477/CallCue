# Read by check.sh and build-app.sh from the top folder of the worktree. Two big builds slow each other
# down, so the worktrees of one clone take turns.

# A stopped script takes its builds along. They would go on without it and keep the lock.
processes_below() {
    local child
    for child in $(pgrep -P $1); do
        print $child
        processes_below $child
    done
}
setopt traps_async
trap 'kill $(processes_below $$) 2>/dev/null; exit 1' INT TERM HUP

# The builds inherit the lock. macOS gives it back when the last of them has ended, however that
# happened. Only waiting has a limit, because a signed build can wait long for someone's password.
mkdir -p .build
lock=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || print .build)/callcue-build.lock
exec {turn}>>"$lock"
if lockf -s -t 0 $turn || { print "Waiting for $(<"$lock")."; lockf -s -t 300 $turn }; then
    print "${ZSH_ARGZERO:t} in ${PWD:t}" >|"$lock"
else
    print "Still not free after 5 minutes. Building anyway, which is only slower."
fi
