#!/bin/bash
# Looks for email addresses and home folder paths in commits that are, or will be, public.
# Usage: check-private-info.sh <commits, as for git rev-list>, for example origin/main..HEAD
# Says where a private value is but never prints it, because the log can be public too.
set -euo pipefail
export LC_ALL=C # Reads any file as plain bytes.

mail='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
home='/(Users|home)/[A-Za-z0-9._-]+'
# Addresses that identify nobody, then two things that only look like addresses: GitHub's SSH
# host and image names such as icon@2x.png.
public='^([^@]+@users\.noreply\.github\.com|noreply@github\.com|noreply@anthropic\.com'
public+='|git@github\.com|[^@]+@[23]x\.(png|jpg|jpeg|pdf))$'

has_private() {
    local found
    grep -qaE "$home" <<<"$1" && return 0
    found=$(grep -oaE "$mail" <<<"$1") || return 1
    grep -qvE "$public" <<<"$found"
}

bad=0
report() {
    echo "FAIL  $1"
    bad=1
}

files=$(mktemp)
trap 'rm -f "$files"' EXIT

# Every commit, not just the last one: a value removed later stays in the public history.
commits=$(git rev-list "$@")
for commit in $commits; do
    short=${commit:0:9}
    show=(git show -s --no-show-signature "$commit")
    author=$("${show[@]}" --format='%an %ae')
    committer=$("${show[@]}" --format='%cn %ce')
    message=$("${show[@]}" --format=%B)
    if has_private "$author"; then report "$short: the author's email address is private"; fi
    if has_private "$committer"; then report "$short: the committer's email address is private"; fi
    if has_private "$message"; then
        report "$short: the commit message has a private address or a home folder path"
    fi

    diff=(git diff-tree --root --no-commit-id -r --cc --no-ext-diff --no-textconv)
    "${diff[@]}" --name-only --diff-filter=d -z "$commit" >"$files"
    while IFS= read -r -d '' file; do
        if has_private "$file"; then
            report "$short: a file name has a private address or a home folder path"
            continue
        fi
        # Added lines only, without their plus sign and the header that repeats the file name.
        added=$("${diff[@]}" -p --unified=0 --text "$commit" -- ":(top,literal)$file" |
            tr -d '\0' | awk '/^@@/ { body = 1 } body && sub(/^\++/, "")')
        if has_private "$added"; then
            report "$short: $file has a private address or a home folder path"
        fi
    done <"$files"
done

if ((bad)); then
    cat <<'HELP'

The values are not shown, because this log can be public. To see them on your own machine:
    git show --format=fuller <commit>
To fix it, change the commits themselves (git commit --amend --reset-author, or git rebase -i).
Removing a value in a later commit leaves it in the history. Commits need a GitHub noreply
address: git config user.email <id>+<name>@users.noreply.github.com
HELP
    exit 1
fi
echo "PASS  no private addresses or home folder paths in $(wc -w <<<"$commits" | tr -d ' ') commit(s)"
