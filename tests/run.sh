#!/bin/sh
set -eu

PROGRAM=${1:-./oxoscope}
CASE_DIR=$(mktemp -d /tmp/oxoscope-test.XXXXXX)
trap 'rm -rf "$CASE_DIR"' EXIT HUP INT TERM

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

awk 'BEGIN {
    for (i = 1; i <= 500; ++i) b[i] = "A"
    b[13]="T"; b[33]="T"; b[53]="T"
    b[63]="C"; b[73]="G"; b[83]="C"
    b[93]="G"; b[103]="C"; b[113]="G"
    b[133]="C"; b[143]="G"; b[183]="N"
    print ">chr1"
    for (i = 1; i <= 500; ++i) printf "%s", b[i]
    printf "\n"
}' >"$CASE_DIR/ref.fa"
samtools faidx "$CASE_DIR/ref.fa"

cat >"$CASE_DIR/cases.sam" <<'EOF'
@HD	VN:1.6	SO:coordinate
@SQ	SN:chr1	LN:500
r01	0	chr1	1	60	5M	*	0	0	AACAA	IIIII
r02	0	chr1	11	60	5M	*	0	0	AAGAA	IIIII
r03	0	chr1	21	60	5M	*	0	0	AAGAA	IIIII
r04	0	chr1	31	60	5M	*	0	0	AACAA	IIIII
r05	0	chr1	41	60	5M	*	0	0	AATAA	IIIII
r06	0	chr1	51	60	5M	*	0	0	AAAAA	IIIII
r07	0	chr1	61	60	5M	*	0	0	AAAAA	IIIII
r08	0	chr1	71	60	5M	*	0	0	AATAA	IIIII
r09	0	chr1	81	60	5M	*	0	0	AAGAA	IIIII
r10	0	chr1	91	60	5M	*	0	0	AACAA	IIIII
r11	0	chr1	101	60	5M	*	0	0	AATAA	IIIII
r12	0	chr1	111	60	5M	*	0	0	AAAAA	IIIII
adjacent	0	chr1	121	60	6M	*	0	0	AACCAA	IIIIII
insertion	0	chr1	131	60	3M1I3M	*	0	0	AAATCAA	IIIIIII
deletion	0	chr1	141	60	3M1D3M	*	0	0	AATGAA	IIIIII
boundary	0	chr1	151	60	5M	*	0	0	CAAAC	IIIII
lowbaseq	0	chr1	161	60	5M	*	0	0	AACAA	II!II
ambread	0	chr1	171	60	5M	*	0	0	AANAA	IIIII
ambref	0	chr1	181	60	5M	*	0	0	AAAAA	IIIII
softclip	0	chr1	191	60	2S5M2S	*	0	0	TTAACAAGG	IIIIIIIII
skip	0	chr1	201	60	3M2N3M	*	0	0	AACCAA	IIIIII
padding	0	chr1	211	60	3M1P3M	*	0	0	AACCAA	IIIIII
missingqual	0	chr1	221	60	5M	*	0	0	AACAA	*
eqx	0	chr1	231	60	2=1X2=	*	0	0	AAGAA	IIIII
lowmapq	0	chr1	241	29	5M	*	0	0	AACAA	IIIII
duplicate	1024	chr1	251	60	5M	*	0	0	AACAA	IIIII
secondary	256	chr1	261	60	5M	*	0	0	AACAA	IIIII
supplementary	2048	chr1	271	60	5M	*	0	0	AACAA	IIIII
qcfail	512	chr1	281	60	5M	*	0	0	AACAA	IIIII
unmapped	4	*	0	0	*	*	0	0	AAAAA	IIIII
EOF

samtools view -b -o "$CASE_DIR/cases.bam" "$CASE_DIR/cases.sam"
"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam" >"$CASE_DIR/result.txt"

for row in \
    '^C>A / G>T +2 +8 +25\.00000$' \
    '^A>C / T>G +3 +109 +2\.75229$' \
    '^A>T / T>A +2 +109 +1\.83486$' \
    '^C>G / G>C +2 +8 +25\.00000$' \
    '^A>G / T>C +3 +109 +2\.75229$' \
    '^C>T / G>A +2 +8 +25\.00000$'; do
    grep -Eq "$row" "$CASE_DIR/result.txt" || fail "substitution row: $row"
done
grep -q '^30 alignments read; 24 analyzed (80.00%).$' "$CASE_DIR/result.txt" || fail "processing report"
grep -q '^117 qualifying bases; 14 clean substitutions.$' "$CASE_DIR/result.txt" || fail "processing counts"
grep -q '^OxoG rate          25.00000%$' "$CASE_DIR/result.txt" || fail "OxoG rate"
grep -q '^Other TV rate      3.09735%$' "$CASE_DIR/result.txt" || fail "background transversion rate"
grep -q '^OxoG enrichment    8.07x$' "$CASE_DIR/result.txt" || fail "OxoG enrichment"
grep -q '^OxoG share of TV   22.22%$' "$CASE_DIR/result.txt" || fail "OxoG fraction"
grep -q '^Rate composition   1.00 : 0.72 : 5.85$' "$CASE_DIR/result.txt" || fail "rate composition"
grep -q '^Substitution burden$' "$CASE_DIR/result.txt" || fail "substitution heading"
grep -q '^Summary$' "$CASE_DIR/result.txt" || fail "summary heading"
grep -q '^Processing report$' "$CASE_DIR/result.txt" || fail "processing heading"
grep -q '^---------------------------------------------------------$' "$CASE_DIR/result.txt" || fail "table separators"
if grep -q '\[primary\]' "$CASE_DIR/result.txt"; then fail "obsolete primary label"; fi
if grep -q "$(printf '\t')" "$CASE_DIR/result.txt"; then fail "tab in human-readable output"; fi
awk '
$0 ~ /^C>A \/ G>T/ { oxo = NR }
$0 ~ /^A>C \/ T>G/ { other1 = NR }
$0 ~ /^A>T \/ T>A/ { other2 = NR }
$0 ~ /^C>G \/ G>C/ { other3 = NR }
$0 ~ /^A>G \/ T>C/ { transition1 = NR }
$0 ~ /^C>T \/ G>A/ { transition2 = NR }
END {
    if (!(other1 == oxo + 2 && other2 == other1 + 1 &&
          other3 == other2 + 1 && transition1 == other3 + 2 &&
          transition2 == transition1 + 1)) exit 1
}' "$CASE_DIR/result.txt" || fail "substitution grouping/order"

"$PROGRAM" -q 61 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam" >"$CASE_DIR/zero.txt"
grep -q 'NA' "$CASE_DIR/zero.txt" || fail "zero-denominator handling"
if grep -Eiq 'nan|inf' "$CASE_DIR/zero.txt"; then fail "unexplained zero-denominator output"; fi
grep -q '^30 alignments read; 0 analyzed (0.00%).$' "$CASE_DIR/zero.txt" || fail "zero-analyzed percentage"

cat >"$CASE_DIR/empty.sam" <<'EOF'
@HD	VN:1.6	SO:coordinate
@SQ	SN:chr1	LN:500
EOF
samtools view -b -o "$CASE_DIR/empty.bam" "$CASE_DIR/empty.sam"
"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/empty.bam" >"$CASE_DIR/empty.txt"
grep -q '^0 alignments read; 0 analyzed (0.00%).$' "$CASE_DIR/empty.txt" || fail "zero-record percentage"
if grep -Eiq 'nan|inf' "$CASE_DIR/empty.txt"; then fail "zero-record NaN/inf"; fi

"${CC:-cc}" $(pkg-config --cflags htslib) -std=c11 -O1 -g -Wall -Wextra \
    -Wpedantic -Wconversion -Wshadow tests/format_table_test.c \
    -o "$CASE_DIR/format_table_test" $(pkg-config --libs htslib)
"$CASE_DIR/format_table_test" >"$CASE_DIR/large.txt"
grep -Eq '^C>A / G>T +18,446,744,073,709,551,615 +18,446,744,073,709,551,615 +100\.00000$' \
    "$CASE_DIR/large.txt" || fail "large uint64 table formatting"
awk '
$0 ~ /^Class / { header = NR; width = length($0) }
$0 ~ /^C>A \/ G>T/ { row = NR; if (length($0) != width) exit 1 }
$0 ~ /^-+$/ { separators++; if (length($0) != width) exit 1 }
END { if (header == 0 || row == 0 || separators != 2) exit 1 }
' "$CASE_DIR/large.txt" || fail "dynamic large table width"
if grep -q "$(printf '\t')" "$CASE_DIR/large.txt"; then fail "tab in large human-readable output"; fi

awk 'BEGIN {
    print "@HD\tVN:1.6\tSO:coordinate"
    print "@SQ\tSN:chr1\tLN:500"
    for (i = 1; i <= 1001; ++i)
        print "comma" i "\t0\tchr1\t1\t60\t5M\t*\t0\t0\tAACAA\tIIIII"
}' >"$CASE_DIR/comma.sam"
samtools view -b -o "$CASE_DIR/comma.bam" "$CASE_DIR/comma.sam"
"$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/comma.bam" >"$CASE_DIR/comma.txt"
grep -Eq '^A>C / T>G +1,001 +5,005 +20\.00000$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped table counts"
grep -q '^1,001 alignments read; 1,001 analyzed (100.00%).$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped processing counts"
grep -q '^5,005 qualifying bases; 1,001 clean substitutions.$' "$CASE_DIR/comma.txt" ||
    fail "comma-grouped observation counts"

"$PROGRAM" --help >"$CASE_DIR/help.txt"
grep -q -- '--reference' "$CASE_DIR/help.txt" || fail "help output"
"$PROGRAM" --version >"$CASE_DIR/version.txt"
test "$(wc -l <"$CASE_DIR/version.txt")" -eq 2 || fail "version line count"
sed -n '1p' "$CASE_DIR/version.txt" |
    grep -Eq '^oxoscope ([0-9a-f]{7}(-dev)?|unknown)$' ||
    fail "version output"
sed -n '2p' "$CASE_DIR/version.txt" |
    grep -Eq '^htslib [0-9A-Za-z][0-9A-Za-z._+-]*$' ||
    fail "HTSlib version output"

"${CC:-cc}" $(pkg-config --cflags htslib) -std=c11 -O1 -g -Wall -Wextra \
    -Wpedantic -Wconversion -Wshadow \
    -DOXOSCOPE_HTSLIB_VERSION='"deliberate-mismatch"' oxoscope.c \
    -o "$CASE_DIR/version_mismatch" $(pkg-config --libs htslib)
if "$CASE_DIR/version_mismatch" --version >"$CASE_DIR/mismatch.out" \
        2>"$CASE_DIR/mismatch.err"; then
    fail "HTSlib version mismatch unexpectedly succeeded"
fi
grep -q '^oxoscope: HTSlib version mismatch: built against deliberate-mismatch, loaded ' \
    "$CASE_DIR/mismatch.err" || fail "HTSlib mismatch versions"
grep -q 'LD_LIBRARY_PATH' "$CASE_DIR/mismatch.err" || fail "HTSlib mismatch hint"

expect_failure 'invalid MAPQ' "$PROGRAM" -q -1 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid MAPQ' "$PROGRAM" -q nope -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid base quality' "$PROGRAM" -Q 255 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'invalid thread count' "$PROGRAM" -t 0 -r "$CASE_DIR/ref.fa" "$CASE_DIR/cases.bam"
expect_failure 'reference FASTA is required' "$PROGRAM" "$CASE_DIR/cases.bam"
expect_failure 'input BAM or CRAM file is required' "$PROGRAM" -r "$CASE_DIR/ref.fa"
expect_failure 'stdin input is not supported' "$PROGRAM" -r "$CASE_DIR/ref.fa" -

cat >"$CASE_DIR/unsorted.sam" <<'EOF'
@HD	VN:1.6	SO:coordinate
@SQ	SN:chr1	LN:500
later	0	chr1	20	60	5M	*	0	0	AAAAA	IIIII
earlier	0	chr1	10	60	5M	*	0	0	AAAAA	IIIII
EOF
samtools view -b -o "$CASE_DIR/unsorted.bam" "$CASE_DIR/unsorted.sam"
expect_failure 'not coordinate sorted' "$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/unsorted.bam"

sed 's/SO:coordinate/SO:queryname/' "$CASE_DIR/cases.sam" >"$CASE_DIR/queryname.sam"
samtools view -b -o "$CASE_DIR/queryname.bam" "$CASE_DIR/queryname.sam"
expect_failure 'not coordinate' "$PROGRAM" -r "$CASE_DIR/ref.fa" "$CASE_DIR/queryname.bam"

awk 'BEGIN { print ">chr1"; for (i=1; i<=499; i++) printf "A"; printf "\n" }' \
    >"$CASE_DIR/wrong.fa"
samtools faidx "$CASE_DIR/wrong.fa"
expect_failure 'incompatible reference' "$PROGRAM" -r "$CASE_DIR/wrong.fa" "$CASE_DIR/cases.bam"

echo "Synthetic tests passed"
