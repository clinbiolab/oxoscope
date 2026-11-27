#!/bin/sh
set -eu

# The caller owns this temporary directory and must remove it on exit.
directory=${1:?usage: generate.sh TEMPORARY_DIRECTORY}
test -d "$directory"
command -v samtools >/dev/null 2>&1 || {
    echo 'Integration tests require samtools; ordinary make test does not.' >&2
    exit 1
}
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
perl "$script_dir/generate.pl" "$directory"
samtools faidx "$directory/ref.fa"
samtools faidx "$directory/wrong.fa"
for name in cases queryname opportunities mapq seq empty unsorted comma portable; do
    samtools view -b -o "$directory/$name.bam" "$directory/$name.sam"
done
samtools view -C --output-fmt-option version=3.0 -T "$directory/ref.fa" \
    -o "$directory/portable.cram" "$directory/portable.bam"
