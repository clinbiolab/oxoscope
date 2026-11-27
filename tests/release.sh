#!/bin/bash
set -euo pipefail
validator=$(cd -- "$(dirname -- "$0")/../scripts" && pwd)/check-release.sh
work=$(mktemp -d /tmp/oxoscope-release-test.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
git init -q
git config user.name 'Oxoscope tests'
git config user.email 'oxoscope.invalid'
git config commit.gpgsign false
git config tag.gpgsign false
mkdir release-notes
printf 'Test release notes.\n' >release-notes/v1.0.0.md
cp release-notes/v1.0.0.md release-notes/v1.0.0-rc.1.md
git add release-notes
git commit -qm initial
git update-ref refs/remotes/origin/main HEAD
git tag -a v1.0.0 -m release
git tag -a v1.0.0-rc.1 -m candidate
bash "$validator" v1.0.0 >result
grep -qx 'prerelease=false' result
bash "$validator" v1.0.0-rc.1 >result
grep -qx 'prerelease=true' result
expect_failure() {
    if bash "$validator" "$1" >out 2>err; then
        echo "Unexpectedly accepted release: $1" >&2
        exit 1
    fi
}
expect_failure v01.0.0
expect_failure v1.0.0-rc.0
git tag v1.1.0
expect_failure v1.1.0
git tag -a v1.2.0 -m 'missing notes'
expect_failure v1.2.0
printf '\n' >release-notes/v1.0.0.md
expect_failure v1.0.0
git restore release-notes/v1.0.0.md
git commit --allow-empty -qm next
expect_failure v1.0.0
git tag -a v2.0.0 -m 'not on main'
expect_failure v2.0.0
echo 'Release tag and notes tests passed'
