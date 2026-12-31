#!/bin/bash
# Looks for email addresses and home folder paths in commits that are, or will be, public.
# Usage: check-private-info.sh <commits, as for git rev-list>, for example origin/main..HEAD
# Says where a private value is but never prints it, because the log can be public too.
set -euo pipefail
export LC_ALL=C # Reads any file as plain bytes.

# A slash may be doubled, escaped as in JSON, or a Windows backslash. The last part of home is any
# byte outside ASCII, for names that are not in English.
slash='[\/]+'
mail='[A-Za-z0-9._%+-]+(@|%40)[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'
home="$slash(Users|home)$slash([A-Za-z0-9._-]|[^ -~[:cntrl:]])+"

# Only these are allowed, and only as a complete match. Commits must come from a noreply address.
# Text may also have made-up examples, GitHub's SSH host and image names such as icon@2x.png.
noreply='[^@%]+@users\.noreply\.github\.com|noreply@(github|anthropic)\.com'
example='[^@%]+@example\.(com|org|net)|git@github\.com|[^@%]+@[23]x\.(png|jpg|jpeg|pdf)'
example+="|$slash(Users|home)$slash(you|Shared|runner)"

has_private() {
    local found
    found=$(grep -oaE "$mail" <<<"$1"; grep -oaE "$home" <<<"$1") || true
    [[ -n "$found" ]] && grep -qavE "^($noreply|$example)$" <<<"$found"
}

bad=0
report() {
    echo "FAIL  $1"
    bad=1
}

check_person() { # author or committer, name, address
    if ! [[ "$3" =~ ^($noreply)$ ]] || has_private "$2"; then
        report "$short: the $1's name or email address is private"
    fi
}

files=$(mktemp)
trap 'rm -f "$files"' EXIT

# Every commit, not just the last one: a value removed later stays in the public history.
commits=$(git rev-list "$@") || {
    echo "FAIL  cannot find the commits to compare. After a force push the old one may be gone."
    exit 2
}
for commit in $commits; do
    short=${commit:0:9}
    show=(git show -s --no-show-signature "$commit")
    check_person author "$("${show[@]}" --format=%an)" "$("${show[@]}" --format=%ae)"
    check_person committer "$("${show[@]}" --format=%cn)" "$("${show[@]}" --format=%ce)"
    message=$("${show[@]}" --format=%B)
    if has_private "$message"; then
        report "$short: the commit message has a private address or a home folder path"
    fi

    diff=(git diff-tree --root --no-commit-id -r --no-ext-diff --no-textconv)
    "${diff[@]}" --cc --name-only --diff-filter=d -z "$commit" >"$files"
    while IFS= read -r -d '' file; do
        if has_private "$file"; then
            report "$short: a file name has a private address or a home folder path"
            continue
        fi
        # Added lines only, without their plus sign and the headers that repeat the file name.
        # A merge is compared with each parent (-m), because --cc leaves out binary files.
        added=$("${diff[@]}" -m -p --unified=0 --text "$commit" -- ":(top,literal)$file" |
            tr -d '\0' | awk '/^diff / { body = 0 } /^@@/ { body = 1 } body && sub(/^\++/, "")')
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
For made-up text, use an address at example.com and the home folder name "you".
HELP
    exit 1
fi
echo "PASS  no private addresses or home folder paths in $(wc -w <<<"$commits" | tr -d ' ') commit(s)"
