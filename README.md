# Oxoscope

Oxoscope is a small, fast command-line QC tool that measures clean, isolated
single-base substitutions directly from coordinate-sorted BAM or CRAM files.
It reports all six reverse-complement-normalized substitution classes, the
absolute `C>A / G>T` rate, its enrichment over a pooled opportunity-normalized
background transversion rate, its fraction of observed transversions, and a
broad opportunity-normalized rate composition.

## Build and test

HTSlib development files must be available through `pkg-config`.

```sh
make
make test
make sanitize
```

## Usage

```sh
./oxoscope [options] -r reference.fa input.bam
./oxoscope [options] -r reference.fa input.cram
```

The FASTA and its `.fai` index must match every sequence name and length in the
alignment header. Input is scanned sequentially and does not need an alignment
index. Run `./oxoscope --help` for option details.

Oxoscope excludes unmapped, secondary, supplementary, duplicate, QC-failed,
and low-MAPQ records. Missing or low base qualities and noncanonical bases do
not contribute observations. A mismatch is counted only when both immediately
adjacent aligned observations are high-quality canonical matches; CIGAR
boundaries, indels, skips, clipping, adjacent mismatches, and alignment ends
therefore prevent it from being counted as a clean substitution.
