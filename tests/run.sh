#!/bin/sh
set -eu

PROGRAM=${1:-./oxoscope}
CASE_DIR=$(mktemp -d /tmp/oxoscope-test.XXXXXX)
trap 'rm -rf "$CASE_DIR"' EXIT
trap 'exit 1' HUP INT TERM

fail()
{
    echo "FAIL: $*" >&2
    exit 1
}

expect_failure()
{
    pattern=$1
    shift
    if "$@" >"$CASE_DIR/failure.out" 2>"$CASE_DIR/failure.err"; then
        fail "command unexpectedly succeeded: $*"
    fi
    grep -q "$pattern" "$CASE_DIR/failure.err" ||
        fail "error did not contain '$pattern': $*"
}

sh ./tests/generate.sh "$CASE_DIR"

"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam" \
    >"$CASE_DIR/result.txt" 2>"$CASE_DIR/result.err"
test ! -s "$CASE_DIR/result.err" || fail "unexpected stderr on successful processing"

for row in \
    '^C>A / G>T +2 +6 +33\.33333$' \
    '^A>C / T>G +3 +9 +33\.33333$' \
    '^A>T / T>A +2 +9 +22\.22222$' \
    '^C>G / G>C +2 +6 +33\.33333$' \
    '^A>G / T>C +3 +9 +33\.33333$' \
    '^C>T / G>A +2 +6 +33\.33333$'; do
    grep -Eq "$row" "$CASE_DIR/result.txt" || fail "substitution row: $row"
done
grep -q '^31 alignments read; 24 analyzed (77.42%).$' "$CASE_DIR/result.txt" || fail "processing report"
grep -q '^117 qualifying bases; 14 clean substitutions.$' "$CASE_DIR/result.txt" || fail "processing counts"
grep -q '^OxoG rate          33.33333%$' "$CASE_DIR/result.txt" || fail "OxoG rate"
grep -q '^Other TV rate      29.16667%$' "$CASE_DIR/result.txt" || fail "background transversion rate"
grep -q '^OxoG enrichment    1.14x$' "$CASE_DIR/result.txt" || fail "OxoG enrichment"
grep -q '^OxoG share of TV   22.22%$' "$CASE_DIR/result.txt" || fail "OxoG fraction"
grep -q '^Rate composition   1.00 : 0.88 : 1.00$' "$CASE_DIR/result.txt" || fail "rate composition"
grep -q '^Substitution burden$' "$CASE_DIR/result.txt" || fail "substitution heading"
grep -q '^Summary$' "$CASE_DIR/result.txt" || fail "summary heading"
grep -q '^Processing report$' "$CASE_DIR/result.txt" || fail "processing heading"
grep -q '^---------------------------------------------------------$' "$CASE_DIR/result.txt" || fail "table separators"
if grep -q '\[primary\]' "$CASE_DIR/result.txt"; then fail "obsolete primary label"; fi
if grep -q "$(printf '\t')" "$CASE_DIR/result.txt"; then fail "tab in human-readable output"; fi
perl -ne '
$oxo = $. if /^C>A \/ G>T/;
$other1 = $. if /^A>C \/ T>G/;
$other2 = $. if /^A>T \/ T>A/;
$other3 = $. if /^C>G \/ G>C/;
$transition1 = $. if /^A>G \/ T>C/;
$transition2 = $. if /^C>T \/ G>A/;
END {
    exit 1 unless $other1 == $oxo + 2 && $other2 == $other1 + 1 &&
        $other3 == $other2 + 1 && $transition1 == $other3 + 2 &&
        $transition2 == $transition1 + 1;
}
' "$CASE_DIR/result.txt" || fail "substitution grouping/order"

"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/opportunities.bam" \
    >"$CASE_DIR/opportunities.txt"
grep -Eq '^A>C / T>G +2 +19 +10\.52632$' "$CASE_DIR/opportunities.txt" ||
    fail "clean A/T opportunities"
grep -Eq '^C>A / G>T +0 +3 +0\.00000$' "$CASE_DIR/opportunities.txt" ||
    fail "clean C/G opportunities"
grep -q '^15 alignments read; 15 analyzed (100.00%).$' \
    "$CASE_DIR/opportunities.txt" || fail "opportunity record counts"
grep -q '^71 qualifying bases; 2 clean substitutions.$' \
    "$CASE_DIR/opportunities.txt" || fail "opportunity processing counts"
"$PROGRAM" -q 61 -r "$CASE_DIR/ref.fa" "$CASE_DIR/opportunities.bam" \
    >"$CASE_DIR/observable.txt"
grep -Eq '^A>C / T>G +2 +19 +10\.52632$' "$CASE_DIR/observable.txt" ||
    fail "unobservable A/T contexts excluded"
grep -Eq '^C>A / G>T +0 +3 +0\.00000$' "$CASE_DIR/observable.txt" ||
    fail "unobservable C/G contexts excluded"
grep -q '^15 alignments read; 10 analyzed (66.67%).$' \
    "$CASE_DIR/observable.txt" || fail "observable record counts"
grep -q '^54 qualifying bases; 2 clean substitutions.$' \
    "$CASE_DIR/observable.txt" || fail "observable processing counts"

"$PROGRAM" -q 254 -r "$CASE_DIR/ref.fa" "$CASE_DIR/mapq.bam" \
    >"$CASE_DIR/mapq.txt"
grep -Eq '^A>C / T>G +1 +1 +100\.00000$' "$CASE_DIR/mapq.txt" ||
    fail "MAPQ 254 accepted and MAPQ 255 excluded"
grep -q '^2 alignments read; 1 analyzed (50.00%).$' "$CASE_DIR/mapq.txt" ||
    fail "unavailable MAPQ record count"
grep -q '^5 qualifying bases; 1 clean substitutions.$' "$CASE_DIR/mapq.txt" ||
    fail "unavailable MAPQ base count"
"$PROGRAM" -q 254 --include-mapq-255 -r "$CASE_DIR/ref.fa" \
    "$CASE_DIR/mapq.bam" >"$CASE_DIR/mapq-255.txt"
grep -Eq '^A>C / T>G +2 +2 +100\.00000$' "$CASE_DIR/mapq-255.txt" ||
    fail "MAPQ 255 override substitution count"
grep -q '^2 alignments read; 2 analyzed (100.00%).$' \
    "$CASE_DIR/mapq-255.txt" || fail "MAPQ 255 override record count"
grep -q '^10 qualifying bases; 2 clean substitutions.$' \
    "$CASE_DIR/mapq-255.txt" || fail "MAPQ 255 override base count"

"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/seq.bam" >"$CASE_DIR/seq.txt"
grep -Eq '^A>C / T>G +1 +1 +100\.00000$' "$CASE_DIR/seq.txt" ||
    fail "missing SEQ substitution count"
grep -q '^2 alignments read; 1 analyzed (50.00%).$' "$CASE_DIR/seq.txt" ||
    fail "missing SEQ record count"
grep -q '^5 qualifying bases; 1 clean substitutions.$' "$CASE_DIR/seq.txt" ||
    fail "missing SEQ base count"

"$PROGRAM" -q 61 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam" >"$CASE_DIR/zero.txt"
grep -q 'NA' "$CASE_DIR/zero.txt" || fail "zero-denominator handling"
if grep -Eiq 'nan|inf' "$CASE_DIR/zero.txt"; then fail "unexplained zero-denominator output"; fi
grep -q '^31 alignments read; 0 analyzed (0.00%).$' "$CASE_DIR/zero.txt" || fail "zero-analyzed percentage"

"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/empty.bam" >"$CASE_DIR/empty.txt"
grep -q '^0 alignments read; 0 analyzed (0.00%).$' "$CASE_DIR/empty.txt" || fail "zero-record percentage"
if grep -Eiq 'nan|inf' "$CASE_DIR/empty.txt"; then fail "zero-record NaN/inf"; fi

"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/comma.bam" >"$CASE_DIR/comma.txt"
grep -Eq '^A>C / T>G +1,001 +1,001 +100\.00000$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped table counts"
grep -q '^1,001 alignments read; 1,001 analyzed (100.00%).$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped processing counts"
grep -q '^5,005 qualifying bases; 1,001 clean substitutions.$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped observation counts"

expect_failure 'invalid MAPQ' "$PROGRAM" -q -1 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid MAPQ' "$PROGRAM" -q 255 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid MAPQ' "$PROGRAM" -q nope -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid base quality' "$PROGRAM" -Q 255 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid thread count' "$PROGRAM" -t 0 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'reference FASTA is required' "$PROGRAM" "$CASE_DIR/cases.bam"
expect_failure 'input BAM or CRAM file is required' "$PROGRAM" -r "$CASE_DIR/ref.fa"
expect_failure 'stdin input is not supported' "$PROGRAM" -r "$CASE_DIR/ref.fa" -

expect_failure 'not coordinate sorted' "$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/unsorted.bam"

expect_failure 'not coordinate' "$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/queryname.bam"

expect_failure 'incompatible reference' "$PROGRAM" -r "$CASE_DIR/wrong.fa" "$CASE_DIR/cases.bam"

sh ./tests/check-runtime.sh "$PROGRAM" "$CASE_DIR"
echo "Generated-data integration tests passed"
