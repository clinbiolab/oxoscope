# Oxoscope

**A fast CLI tool for detecting excess OxoG-class (C>A / G>T) substitutions in BAM/CRAM files.**

Oxoscope looks for an excess of C>A / G>T substitutions, a sequencing-data signature associated with oxidative DNA damage during library preparation. Such artifacts can masquerade as real low-frequency variants and may survive simple variant-level filters.

Oxoscope does not call variants or use an external VCF; it measures the **global substitution signature** from aligned reads and reports how strongly C>A / G>T substitutions are enriched relative to the pooled non-OxoG transversion background. For each qualifying alignment, Oxoscope compares the read sequence with the reference genome and counts isolated single-base mismatches flanked by qualifying matching bases within the same alignment block. Complementary substitutions are combined into six classes:

* C>A / G>T — the OxoG-associated class
* A>C / T>G
* A>T / T>A
* C>G / G>C
* A>G / T>C
* C>T / G>A

Each class is normalized by the number of qualifying reference bases flanked by qualifying matching bases, the contexts in which that substitution could have been counted.

## Installation

### Release binary (Linux x86-64)

Tagged [GitHub Releases](https://github.com/clinbiolab/oxoscope/releases) provide
an archive and a `.sha256` file. Download both files for the chosen version,
verify the checksum, extract the archive and run `oxoscope` from its directory:

```bash
sha256sum --check 'oxoscope-<version>-linux-x86_64.tar.gz.sha256'
tar -xzf 'oxoscope-<version>-linux-x86_64.tar.gz'
'./oxoscope-<version>-linux-x86_64/oxoscope' --version
```

The binary targets Debian 11+ / Ubuntu 22.04 LTS+ on x86-64 (GLIBC 2.31 or later).
HTSlib and the compression libraries are embedded; installing HTSlib, samtools,
Docker or a compiler is not required to run it. Reference FASTA and its existing
`.fai` index are still required. Release binaries support local files; HTSlib
plugins, curl, S3 and GCS support are disabled. Libdeflate, zlib, bzip2 and LZMA
support are included.

The archive includes the applicable licenses and `BUILDINFO.txt` with source
revisions, builder image, compiler flags and Debian package versions.

### Build from source

Oxoscope requires a C compiler, standard build tools, pkg-config and **HTSlib
1.17 or later**. Ordinary `make` uses installed dependencies and downloads nothing.

```bash
git clone https://github.com/clinbiolab/oxoscope.git
cd oxoscope
make
```

On Debian-based systems whose repositories provide HTSlib 1.17 or later:

```bash
sudo apt-get update
sudo apt-get install build-essential pkg-config libhts-dev
pkg-config --atleast-version=1.17 htslib
```

Debian 11 and Ubuntu 22.04 ship older HTSlib versions. Use the release binary on
those systems, or build a suitable HTSlib yourself and select it as below.

To build against a configured and successfully built HTSlib source tree instead of the system HTSlib:

```bash
make clean
make HTSLIB=/path/to/htslib
```

The tree must contain `htslib-uninstalled.pc` and the built shared library. The executable must then be run with the same HTSlib version available to the dynamic loader, for example on Linux:

```bash
LD_LIBRARY_PATH=/path/to/htslib ./oxoscope ...
```

Oxoscope records the HTSlib version it was built against and refuses to run if the loaded runtime version does not match.

## Testing

`make test` runs native formatting, CLI, version and release-policy checks. It
uses the build dependencies, Git, Bash and Perl, and does **not** require samtools.
`make sanitize` runs the native checks with AddressSanitizer and UBSan.

The optional `make test-integration` additionally requires samtools. A Perl
recipe constructs artificial references and reads from lengths, positions and
numeric substitutions in temporary directories. Samtools creates the temporary
BAM/CRAM files there. Tests check expected counts and agreement between BAM and
CRAM with one and two decoding threads. Temporary data is removed on success,
failure or interruption; it is never committed, downloaded as a fixture, included
in a release, or uploaded as a CI artifact.

## CI and releases

CI runs on branch pushes and pull requests. A merge is covered by the resulting
branch push. Both CI and tagged releases call the same build procedure:

```bash
bash scripts/ci-build.sh
```

This explicit release procedure requires Docker and a clean Git checkout. It
installs build/test packages from Debian's signed archive repositories in a
disposable Debian 11 container, checks out
HTSlib at the full commit pinned in `scripts/release.env`, initializes its pinned
htscodecs submodule, and generates configure using `autoreconf -i`. No HTSlib
submodule is added to Oxoscope. Compression archives come from Debian packages;
the resulting executable retains only glibc-family shared dependencies.

The procedure tests the build, packages only explicitly selected release files,
and runs the extracted executable in clean Debian 11 and Ubuntu 22.04 containers
without samtools or HTSlib installed and with networking disabled. Generated
inputs remain in temporary storage on that runner. CI uploads only the tested
archive and checksum. Image/source pins are fixed; Debian package sources and
versions are recorded in `BUILDINFO.txt`.

To publish, commit a nonempty `release-notes/<tag>.md`, merge the release commit
into `main`, then create and push an annotated `vX.Y.Z` or `vX.Y.Z-rc.N` tag.
The [release notes instructions](release-notes/README.md) describe this policy.
Release notes become the GitHub Release description. Publishing runs only after
the build and compatibility tests pass, in a separate job with write permission.
Existing releases are never overwritten.

## Usage

```bash
./oxoscope [options] -r reference.fa input.bam
./oxoscope [options] -r reference.fa input.cram
```

The reference is required for both BAM and CRAM and must already have a corresponding `.fai` index. Reference contig names and lengths must match the alignment header. Input is read sequentially, so a BAM/CRAM index is not required. Standard input is not supported.

The alignment file must be coordinate-sorted. Oxoscope checks the header sort declaration when present and also verifies reference/position order while scanning.

## Options

```
  -r, --reference FILE     Reference FASTA (.fai index required)
  -q, --mapq INT           Minimum mapping quality, 0–254 [30]
                           Note: MAPQ 255 is excluded unless explicitly included
      --include-mapq-255   Include MAPQ 255 regardless of -q
                           Note: useful for aligners such as STAR
  -Q, --baseq INT          Minimum base quality, 0–254 [20]
  -t, --threads INT        HTSlib decoding threads [2]
  -h, --help               Show help and exit
      --version            Show version and exit
```

Unmapped, secondary, supplementary, duplicate, vendor/platform QC-failed, and missing-SEQ records are excluded, as are records below the MAPQ threshold. Proper pairing and a mapped mate are not required. Oxoscope does not correct overlapping mates, so overlapping observations may contribute independently.

At the base level, only canonical A, C, G, and T read/reference observations meeting the base-quality threshold are eligible. Ambiguous bases and missing qualities are excluded. A mismatch is counted only when its immediate aligned neighbors on both sides are qualifying matches; mismatches at alignment-block boundaries, in adjacent mismatch runs, or next to insertions, deletions, reference skips, or clipping are not counted. The same flank requirement defines substitution opportunities: a central eligible observation contributes an opportunity only when both immediate aligned neighbors are qualifying matches. Oxoscope compares the packed read sequence directly with the reference and does not use MD tags.

## Example

Here is a typical result for the publicly available GIAB NA12878 exome:

* [BAM](https://ftp.ncbi.nlm.nih.gov/ReferenceSamples/giab/data/NA12878/Garvan_NA12878_HG001_HiSeq_Exome/project.NIST_NIST7035_H7AP8ADXX_TAAGGCGA_1_NA12878.bwa.markDuplicates.bam)
* [Reference FASTA](https://hgdownload.soe.ucsc.edu/goldenPath/hg19/bigZips/hg19.fa.gz)

Decompress the reference and create its FASTA index first (`samtools faidx hg19.fa`).

```bash
./oxoscope -r hg19.fa \
  project.NIST_NIST7035_H7AP8ADXX_TAAGGCGA_1_NA12878.bwa.markDuplicates.bam
```

```text
Substitution burden

Class          Substitutions    Opportunities    Rate (%)
---------------------------------------------------------
C>A / G>T            887,358    1,396,635,974     0.06354

A>C / T>G            166,828    1,485,114,532     0.01123
A>T / T>A            146,879    1,485,114,532     0.00989
C>G / G>C            229,352    1,396,635,974     0.01642

A>G / T>C            801,497    1,485,114,532     0.05397
C>T / G>A            840,146    1,396,635,974     0.06015
---------------------------------------------------------

Summary

OxoG rate          0.06354%
Other TV rate      0.01244%
OxoG enrichment    5.11x
OxoG share of TV   62.03%
Rate composition   1.00 : 0.22 : 1.12

Processing report

39,731,146 alignments read; 31,360,641 analyzed (78.93%).
2,998,805,686 qualifying bases; 3,072,060 clean substitutions.
```

`Substitutions` is the number of qualifying mismatches in each complementary substitution class. `Opportunities` is the corresponding number of qualifying reference-base observations with qualifying matching bases on both immediate aligned flanks, and `Rate (%)` is their ratio expressed as a percentage.

`OxoG rate` is the opportunity-normalized C>A / G>T rate. `Other TV rate` pools the substitution counts and opportunities of the other three transversion classes; it is not a mean of their individual rates. `OxoG enrichment` is the OxoG rate divided by that pooled background rate. `OxoG share of TV` is the count-based fraction of all observed transversions belonging to the C>A / G>T class. `Rate composition` is the opportunity-normalized aggregate rate ratio `transitions : other-TV : OxoG`, with the transition rate fixed to 1.00.

The final processing report shows the number of records read, the number passing record-level filters, their percentage, the qualifying aligned-base observations, and the clean substitutions counted.

## Interpretation

Oxoscope's output is advisory: it does not apply a universal threshold, label a sample as good or bad, or decide whether individual variants are artifacts.

The reported substitution profile is intended to be interpreted in the context of the assay, library preparation, sequencing platform, other samples from the same workflow, and the requirements of downstream analysis.

## Memory usage

The current implementation keeps the complete reference sequence of the active contig in memory. For a human reference, peak memory use is therefore typically in the hundreds of megabytes.

With CRAM input, HTSlib also loads reference sequence internally and may keep additional contigs live during threaded decoding, so CRAM can require substantially more memory than BAM. Memory use remains bounded by reference and decoder state rather than growing with the number of alignments processed.

## AI use disclosure

Oxoscope was developed with extensive assistance from OpenAI Codex and ChatGPT, including implementation, code review, testing, performance investigation, and documentation. Scientific requirements, validation, and final design decisions were human-directed.

## License

Oxoscope is licensed under the [Apache License 2.0](LICENSE).
