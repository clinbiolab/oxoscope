#!/bin/sh
set -eu

SOURCE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CASE_DIR=$(mktemp -d /tmp/oxoscope-version-test.XXXXXX)
trap 'rm -rf "$CASE_DIR"' EXIT
trap 'exit 1' HUP INT TERM

if test -n "${HTSLIB:-}"; then
    HTSLIB=$(CDPATH= cd -- "$HTSLIB" && pwd)
fi

fail()
{
    echo "FAIL: $*" >&2
    exit 1
}

expect_version()
{
    directory=$1
    expected=$2

    if test -n "${HTSLIB:-}"; then
        make --no-print-directory -C "$directory" HTSLIB="$HTSLIB" >/dev/null
    else
        make --no-print-directory -C "$directory" >/dev/null
    fi
    actual=$("$directory/oxoscope" --version)
    first=$(printf '%s\n' "$actual" | sed -n '1p')
    second=$(printf '%s\n' "$actual" | sed -n '2p')
    test "$first" = "oxoscope $expected" ||
        fail "expected 'oxoscope $expected', got '$first'"
    printf '%s\n' "$second" |
        grep -Eq '^htslib [0-9A-Za-z][0-9A-Za-z._+-]*$' ||
        fail "invalid loaded HTSlib version '$second'"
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

mkdir "$CASE_DIR/not-htslib"
if make --no-print-directory -C "$CASE_DIR/repository" \
        HTSLIB="$CASE_DIR/not-htslib" >"$CASE_DIR/bad.out" 2>"$CASE_DIR/bad.err"; then
    fail "invalid HTSLIB tree unexpectedly built"
fi
grep -q 'is not a usable configured and built HTSlib tree' "$CASE_DIR/bad.err" ||
    fail "invalid HTSLIB tree error"

echo "Version tests passed"
