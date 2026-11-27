#!/bin/sh
set -eu

PROGRAM=${1:-./oxoscope}
CASE_DIR=$(mktemp -d /tmp/oxoscope-native-test.XXXXXX)
trap 'rm -rf "$CASE_DIR"' EXIT
trap 'exit 1' HUP INT TERM

fail()
{
    echo "FAIL: $*" >&2
    exit 1
}

if test -n "${HTSLIB:-}"; then
    HTSLIB=$(CDPATH= cd -- "$HTSLIB" && pwd)
    PKG_CONFIG_PATH="$HTSLIB${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    export PKG_CONFIG_PATH
    hts_package=htslib-uninstalled
else
    hts_package=htslib
fi
hts_pkg_config()
{
    "${PKG_CONFIG:-pkg-config}" "$@" "$hts_package"
}

"${CC:-cc}" $(hts_pkg_config --cflags) -std=c11 -O1 -g -Wall -Wextra \
    -Wpedantic -Wconversion -Wshadow tests/format_table_test.c \
    -o "$CASE_DIR/format_table_test" $(hts_pkg_config --libs)
"$CASE_DIR/format_table_test" >"$CASE_DIR/large.txt"
grep -Eq '^C>A / G>T +18,446,744,073,709,551,615 +18,446,744,073,709,551,615 +100\.00000$' \
    "$CASE_DIR/large.txt" || fail "large uint64 table formatting"
perl -ne '
chomp;
if (/^Class /) { $header = $.; $width = length }
if (/^C>A \/ G>T/) { $row = $.; $bad = 1 if length != $width }
if (/^-+$/) { ++$separators; $bad = 1 if length != $width }
END { exit 1 if !$header || !$row || $separators != 2 || $bad }
' "$CASE_DIR/large.txt" || fail "dynamic large table width"
if grep -q "$(printf '\t')" "$CASE_DIR/large.txt"; then fail "tab in large human-readable output"; fi

"$PROGRAM" --help >"$CASE_DIR/help.txt"
cat >"$CASE_DIR/help.expected" <<'EOF'
Usage: oxoscope [options] -r reference.fa input.bam|input.cram

Detect clean, isolated substitution burdens in coordinate-sorted alignments.

Options:
  -r, --reference FILE     Reference FASTA (.fai index required)
  -q, --mapq INT           Minimum mapping quality, 0–254 [30]
                           Note: MAPQ 255 is excluded unless explicitly included
      --include-mapq-255   Include MAPQ 255 regardless of -q
                           Note: useful for aligners such as STAR
  -Q, --baseq INT          Minimum base quality, 0–254 [20]
  -t, --threads INT        HTSlib decoding threads [2]
  -h, --help               Show help and exit
      --version            Show version and exit
EOF
cmp -s "$CASE_DIR/help.expected" "$CASE_DIR/help.txt" || fail "help output"
"$PROGRAM" --version >"$CASE_DIR/version.txt" 2>"$CASE_DIR/version.err"
test ! -s "$CASE_DIR/version.err" || fail "unexpected version stderr output"
test "$(wc -l <"$CASE_DIR/version.txt")" -eq 2 || fail "version line count"
sed -n '1p' "$CASE_DIR/version.txt" |
    grep -Eq '^oxoscope ([0-9a-f]{7}|v[0-9]+\.[0-9]+\.[0-9]+(-rc\.[0-9]+)?|unknown)(-dev)?$' ||
    fail "version output"
sed -n '2p' "$CASE_DIR/version.txt" |
    grep -Eq '^htslib [0-9A-Za-z][0-9A-Za-z._+-]*$' ||
    fail "HTSlib version output"

"${CC:-cc}" $(hts_pkg_config --cflags) -std=c11 -O1 -g -Wall -Wextra \
    -Wpedantic -Wconversion -Wshadow \
    -DOXOSCOPE_HTSLIB_VERSION='"deliberate-mismatch"' oxoscope.c \
    -o "$CASE_DIR/version_mismatch" $(hts_pkg_config --libs)
if "$CASE_DIR/version_mismatch" --version >"$CASE_DIR/mismatch.out" \
        2>"$CASE_DIR/mismatch.err"; then
    fail "HTSlib version mismatch unexpectedly succeeded"
fi
grep -q '^oxoscope: HTSlib version mismatch: built against deliberate-mismatch, loaded ' \
    "$CASE_DIR/mismatch.err" || fail "HTSlib mismatch versions"
grep -q 'LD_LIBRARY_PATH' "$CASE_DIR/mismatch.err" || fail "HTSlib mismatch hint"

echo "Native tests passed (no samtools required)"
