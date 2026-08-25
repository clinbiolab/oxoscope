#!/bin/sh
set -eu

SOURCE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CASE_DIR=$(mktemp -d /tmp/oxoscope-version-test.XXXXXX)
trap 'rm -rf "$CASE_DIR"' EXIT HUP INT TERM

fail()
{
    echo "FAIL: $*" >&2
    exit 1
}

expect_version()
{
    directory=$1
    expected=$2

    make --no-print-directory -C "$directory" >/dev/null
    actual=$("$directory/oxoscope" --version)
    test "$actual" = "oxoscope $expected" ||
        fail "expected 'oxoscope $expected', got '$actual'"
}

mkdir "$CASE_DIR/repository"
cp "$SOURCE_DIR/Makefile" "$SOURCE_DIR/oxoscope.c" "$CASE_DIR/repository/"
printf 'tracked\n' >"$CASE_DIR/repository/tracked.txt"
git -C "$CASE_DIR/repository" init -q
git -C "$CASE_DIR/repository" add Makefile oxoscope.c tracked.txt
git -C "$CASE_DIR/repository" -c user.name=Oxoscope \
    -c user.email=oxoscope.invalid commit -qm initial

digest=$(git -C "$CASE_DIR/repository" rev-parse --short=7 HEAD)
expect_version "$CASE_DIR/repository" "$digest"

printf 'modified\n' >>"$CASE_DIR/repository/tracked.txt"
expect_version "$CASE_DIR/repository" "$digest-dev"

git -C "$CASE_DIR/repository" add tracked.txt
expect_version "$CASE_DIR/repository" "$digest-dev"

git -C "$CASE_DIR/repository" restore --staged tracked.txt
git -C "$CASE_DIR/repository" restore tracked.txt
printf 'untracked\n' >"$CASE_DIR/repository/untracked.txt"
expect_version "$CASE_DIR/repository" "$digest"

rm "$CASE_DIR/repository/tracked.txt"
expect_version "$CASE_DIR/repository" "$digest-dev"

mkdir "$CASE_DIR/outside-git"
cp "$SOURCE_DIR/Makefile" "$SOURCE_DIR/oxoscope.c" "$CASE_DIR/outside-git/"
expect_version "$CASE_DIR/outside-git" unknown

echo "Version tests passed"
