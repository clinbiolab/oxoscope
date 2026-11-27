#!/bin/bash
set -euo pipefail

tag=${1:?usage: check-release.sh TAG}
pattern='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.([1-9][0-9]*))?$'
[[ "$tag" =~ $pattern ]] || {
    echo 'Release tag must be vX.Y.Z or vX.Y.Z-rc.N (N >= 1, no leading zeroes).' >&2
    exit 1
}
[[ $(git cat-file -t "refs/tags/$tag") == tag ]] || {
    echo 'Release tags must be annotated.' >&2
    exit 1
}
[[ $(git rev-parse HEAD) == $(git rev-parse "refs/tags/$tag^{commit}") ]] || {
    echo 'Checkout does not match the tagged commit.' >&2
    exit 1
}
git merge-base --is-ancestor HEAD refs/remotes/origin/main || {
    echo 'Release commit must be contained in origin/main.' >&2
    exit 1
}
notes="release-notes/$tag.md"
[[ -f "$notes" && -s "$notes" && ! -L "$notes" ]] || {
    echo "Missing or empty release notes: $notes" >&2
    exit 1
}
git ls-files --error-unmatch "$notes" >/dev/null
grep -q '[^[:space:]]' "$notes" || { echo 'Release notes are blank.' >&2; exit 1; }
prerelease=false
[[ "$tag" != *-rc.* ]] || prerelease=true
printf 'tag=%s\nversion=%s\nprerelease=%s\n' "$tag" "${tag#v}" "$prerelease"
