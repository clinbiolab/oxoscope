#!/bin/sh
set -eu

program=${1:?usage: check-runtime.sh PROGRAM GENERATED_FIXTURE_DIRECTORY}
fixtures=${2:?usage: check-runtime.sh PROGRAM GENERATED_FIXTURE_DIRECTORY}
work=$(mktemp -d /tmp/oxoscope-runtime.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

"$program" --version
"$program" --help >/dev/null
for format in bam cram; do
    for threads in 1 2; do
        output="$work/$format-$threads.txt"
        "$program" -t "$threads" -r "$fixtures/ref.fa" \
            "$fixtures/portable.$format" >"$output"
        # Independently specified expectations, not just BAM/CRAM agreement.
        for class in 'C>A / G>T' 'A>C / T>G' 'A>T / T>A' \
                     'C>G / G>C' 'A>G / T>C' 'C>T / G>A'; do
            grep -Eq "^$class +2,048 +6,144 +33\\.33333$" "$output"
        done
        grep -q '^12,288 alignments read; 12,288 analyzed (100.00%).$' "$output"
        grep -q '^61,440 qualifying bases; 12,288 clean substitutions.$' "$output"
        cmp "$work/bam-1.txt" "$output"
    done
done
echo 'BAM/CRAM runtime tests passed (one and two decoding threads)'
