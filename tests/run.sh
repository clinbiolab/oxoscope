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

awk -F '\t' '
BEGIN {
    expected["A>C / T>G"]="3 109"
    expected["A>G / T>C"]="3 109"
    expected["A>T / T>A"]="2 109"
    expected["C>A / G>T [primary]"]="2 8"
    expected["C>G / G>C"]="2 8"
    expected["C>T / G>A"]="2 8"
}
$1 in expected {
    if (($2 " " $3) != expected[$1]) exit 1
    seen++
}
END { if (seen != 6) exit 1 }
' "$CASE_DIR/result.txt" || fail "substitution counts or opportunities differ"

grep -q '^Alignment records read:	30$' "$CASE_DIR/result.txt" || fail "record count"
grep -q '^Alignment records passing filters:	24$' "$CASE_DIR/result.txt" || fail "passing count"
grep -q '^Qualifying aligned base observations:	117$' "$CASE_DIR/result.txt" || fail "observation count"
grep -q '^Clean substitutions counted:	14$' "$CASE_DIR/result.txt" || fail "clean count"

"$PROGRAM" --help >"$CASE_DIR/help.txt"
grep -q -- '--reference' "$CASE_DIR/help.txt" || fail "help output"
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
