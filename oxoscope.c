#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <getopt.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <htslib/faidx.h>
#include <htslib/hts.h>
#include <htslib/kstring.h>
#include <htslib/sam.h>

#ifndef OXOSCOPE_VERSION
#define OXOSCOPE_VERSION "unknown"
#endif

#ifndef OXOSCOPE_HTSLIB_VERSION
#define OXOSCOPE_HTSLIB_VERSION "unknown"
#endif

enum { NCLASS = 6, MAPQ_UNAVAILABLE = 255 };

static const char *const class_names[NCLASS] = {
    "A>C / T>G", "A>G / T>C", "A>T / T>A",
    "C>A / G>T", "C>G / G>C", "C>T / G>A"
};

typedef struct {
    uint64_t records_read;
    uint64_t records_passing;
    uint64_t observations;
    uint64_t substitutions[NCLASS];
    uint64_t opportunities_at;
    uint64_t opportunities_cg;
} stats_t;

typedef struct {
    const char *reference;
    const char *input;
    int mapq;
    int baseq;
    int threads;
    int include_mapq_255;
} options_t;

static void usage(FILE *stream)
{
    fprintf(stream,
            "Usage: oxoscope [options] -r reference.fa input.bam|input.cram\n"
            "\n"
            "Detect clean, isolated substitution burdens in coordinate-sorted alignments.\n"
            "\n"
            "Options:\n"
            "  -r, --reference FILE     Reference FASTA (.fai index required)\n"
            "  -q, --mapq INT           Minimum mapping quality, 0–254 [30]\n"
            "                           Note: MAPQ 255 is excluded unless explicitly included\n"
            "      --include-mapq-255   Include MAPQ 255 regardless of -q\n"
            "                           Note: useful for aligners such as STAR\n"
            "  -Q, --baseq INT          Minimum base quality, 0–254 [20]\n"
            "  -t, --threads INT        HTSlib decoding threads [2]\n"
            "  -h, --help               Show help and exit\n"
            "      --version            Show version and exit\n");
}

static int parse_int(const char *text, int min, int max, const char *name, int *out)
{
    char *end = NULL;
    long value;

    errno = 0;
    value = strtol(text, &end, 10);
    if (errno != 0 || end == text || *end != '\0' || value < min || value > max) {
        fprintf(stderr, "oxoscope: invalid %s '%s' (expected %d..%d)\n",
                name, text, min, max);
        return -1;
    }
    *out = (int)value;
    return 0;
}

static int parse_options(int argc, char **argv, options_t *opt)
{
    enum { OPT_VERSION = 1000, OPT_INCLUDE_MAPQ_255 };
    static const struct option long_options[] = {
        {"reference", required_argument, NULL, 'r'},
        {"mapq", required_argument, NULL, 'q'},
        {"include-mapq-255", no_argument, NULL, OPT_INCLUDE_MAPQ_255},
        {"baseq", required_argument, NULL, 'Q'},
        {"threads", required_argument, NULL, 't'},
        {"help", no_argument, NULL, 'h'},
        {"version", no_argument, NULL, OPT_VERSION},
        {NULL, 0, NULL, 0}
    };
    int c;

    *opt = (options_t){.mapq = 30, .baseq = 20, .threads = 2};
    while ((c = getopt_long(argc, argv, "r:q:Q:t:h", long_options, NULL)) != -1) {
        switch (c) {
        case 'r': opt->reference = optarg; break;
        case 'q':
            if (parse_int(optarg, 0, MAPQ_UNAVAILABLE - 1,
                          "MAPQ", &opt->mapq) < 0) return -1;
            break;
        case 'Q':
            if (parse_int(optarg, 0, 254, "base quality", &opt->baseq) < 0) return -1;
            break;
        case 't':
            if (parse_int(optarg, 1, 256, "thread count", &opt->threads) < 0) return -1;
            break;
        case 'h': usage(stdout); exit(EXIT_SUCCESS);
        case OPT_INCLUDE_MAPQ_255: opt->include_mapq_255 = 1; break;
        case OPT_VERSION:
            printf("oxoscope %s\nhtslib %s\n", OXOSCOPE_VERSION, hts_version());
            exit(EXIT_SUCCESS);
        default: usage(stderr); return -1;
        }
    }

    if (opt->reference == NULL) {
        fprintf(stderr, "oxoscope: a reference FASTA is required (-r/--reference)\n");
        return -1;
    }
    if (optind >= argc) {
        fprintf(stderr, "oxoscope: an input BAM or CRAM file is required\n");
        return -1;
    }
    if (optind + 1 != argc) {
        fprintf(stderr, "oxoscope: expected exactly one input file\n");
        return -1;
    }
    if (strcmp(argv[optind], "-") == 0) {
        fprintf(stderr, "oxoscope: stdin input is not supported in version 1\n");
        return -1;
    }
    opt->input = argv[optind];
    return 0;
}

static int check_header_sort(sam_hdr_t *hdr)
{
    kstring_t value = KS_INITIALIZE;
    int rc = sam_hdr_find_tag_hd(hdr, "SO", &value);

    if (rc == 0 && strcmp(value.s, "coordinate") != 0) {
        fprintf(stderr, "oxoscope: input header declares sort order '%s', not coordinate\n",
                value.s);
        ks_free(&value);
        return -1;
    }
    if (rc < 0) {
        fprintf(stderr, "oxoscope: warning: input header has no sort-order declaration; "
                        "verifying coordinate order while reading\n");
    }
    ks_free(&value);
    return 0;
}

static int check_reference(const sam_hdr_t *hdr, const faidx_t *fai,
                           const char *reference)
{
    int nref = sam_hdr_nref(hdr);

    if (nref <= 0) {
        fprintf(stderr, "oxoscope: input header contains no reference sequences\n");
        return -1;
    }
    for (int tid = 0; tid < nref; ++tid) {
        const char *name = sam_hdr_tid2name(hdr, tid);
        hts_pos_t header_len = sam_hdr_tid2len(hdr, tid);
        hts_pos_t reference_len;

        if (name == NULL || !faidx_has_seq(fai, name)) {
            fprintf(stderr, "oxoscope: incompatible reference '%s': contig '%s' "
                            "from the alignment header is absent\n",
                    reference, name != NULL ? name : "(unknown)");
            return -1;
        }
        reference_len = faidx_seq_len64(fai, name);
        if (reference_len < 0 || reference_len != header_len) {
            fprintf(stderr, "oxoscope: incompatible reference '%s': contig '%s' "
                            "length is %" PRId64 " in FASTA but %" PRId64
                            " in alignment header\n",
                    reference, name, (int64_t)reference_len, (int64_t)header_len);
            return -1;
        }
    }
    return 0;
}

static inline uint8_t reference_code(unsigned char base)
{
    static const uint8_t code[256] = {
        ['A'] = 1, ['a'] = 1, ['C'] = 2, ['c'] = 2,
        ['G'] = 3, ['g'] = 3, ['T'] = 4, ['t'] = 4
    };
    return code[base];
}

static inline uint8_t read_code(uint8_t packed_code)
{
    static const uint8_t code[16] = {
        [1] = 1, [2] = 2, [4] = 3, [8] = 4
    };
    return code[packed_code];
}

static inline uint8_t substitution_class(uint8_t ref, uint8_t read)
{
    static const uint8_t classes[5][5] = {
        {0, 0, 0, 0, 0},
        {0, 0, 0, 1, 2}, /* A>C, A>G, A>T */
        {0, 3, 0, 4, 5}, /* C>A, C>G, C>T */
        {0, 5, 4, 0, 3}, /* G>A, G>C, G>T */
        {0, 2, 1, 0, 0}  /* T>A, T>C, T>G */
    };
    return classes[ref][read];
}

static int scan_record(const bam1_t *record, const char *reference,
                       hts_pos_t reference_len, int min_baseq, stats_t *stats)
{
    const uint32_t *cigar = bam_get_cigar(record);
    const uint8_t *sequence = bam_get_seq(record);
    const uint8_t *quality = bam_get_qual(record);
    hts_pos_t rpos = record->core.pos;
    int64_t qpos = 0;
    int64_t qlen = record->core.l_qseq;
    int left_match = 0;
    int pending = 0;
    uint8_t pending_class = 0;
    uint8_t pending_opportunity_ref = 0;

    if (qlen <= 0) return 0;

    for (uint32_t ci = 0; ci < record->core.n_cigar; ++ci) {
        uint32_t packed = cigar[ci];
        uint32_t length = bam_cigar_oplen(packed);
        int op = bam_cigar_op(packed);

        if (length == 0) {
            fprintf(stderr, "oxoscope: malformed zero-length CIGAR operation in read '%s'\n",
                    bam_get_qname(record));
            return -1;
        }

        if (op == BAM_CMATCH || op == BAM_CEQUAL || op == BAM_CDIFF) {
            if (qpos > qlen - (int64_t)length || rpos < 0 ||
                (hts_pos_t)length > reference_len - rpos) {
                fprintf(stderr, "oxoscope: alignment for read '%s' extends beyond its "
                                "read sequence or reference contig\n", bam_get_qname(record));
                return -1;
            }
            for (uint32_t i = 0; i < length; ++i, ++qpos, ++rpos) {
                uint8_t ref = reference_code((unsigned char)reference[rpos]);
                uint8_t read = read_code(bam_seqi(sequence, qpos));
                uint8_t qual = quality[qpos];
                int eligible = ref != 0 && read != 0 && qual != 255 && qual >= min_baseq;
                int match = eligible && ref == read;

                if (pending_opportunity_ref != 0) {
                    if (match) {
                        if (pending_opportunity_ref == 1 ||
                            pending_opportunity_ref == 4)
                            ++stats->opportunities_at;
                        else
                            ++stats->opportunities_cg;
                    }
                    pending_opportunity_ref = 0;
                }

                if (pending) {
                    if (match) {
                        ++stats->substitutions[pending_class];
                    }
                    pending = 0;
                }

                if (eligible) {
                    ++stats->observations;
                    if (left_match) pending_opportunity_ref = ref;

                    if (!match) {
                        if (left_match) {
                            pending = 1;
                            pending_class = substitution_class(ref, read);
                        }
                        left_match = 0;
                    } else {
                        left_match = 1;
                    }
                } else {
                    left_match = 0;
                }
            }
        } else if (op == BAM_CINS || op == BAM_CSOFT_CLIP) {
            if (qpos > qlen - (int64_t)length) {
                fprintf(stderr, "oxoscope: CIGAR for read '%s' consumes beyond its sequence\n",
                        bam_get_qname(record));
                return -1;
            }
            qpos += length;
            left_match = pending = pending_opportunity_ref = 0;
        } else if (op == BAM_CDEL || op == BAM_CREF_SKIP) {
            if (rpos < 0 || (hts_pos_t)length > reference_len - rpos) {
                fprintf(stderr, "oxoscope: CIGAR for read '%s' consumes beyond contig\n",
                        bam_get_qname(record));
                return -1;
            }
            rpos += length;
            left_match = pending = pending_opportunity_ref = 0;
        } else if (op == BAM_CHARD_CLIP || op == BAM_CPAD) {
            left_match = pending = pending_opportunity_ref = 0;
        } else {
            fprintf(stderr, "oxoscope: unsupported CIGAR operation %d in read '%s'\n",
                    op, bam_get_qname(record));
            return -1;
        }
    }

    if (qpos != qlen) {
        fprintf(stderr, "oxoscope: CIGAR for read '%s' consumes %" PRId64
                        " query bases but sequence has %" PRId64 "\n",
                bam_get_qname(record), qpos, qlen);
        return -1;
    }
    return 0;
}

static int process(const options_t *opt, stats_t *stats)
{
    const uint16_t excluded = BAM_FUNMAP | BAM_FSECONDARY | BAM_FSUPPLEMENTARY |
                              BAM_FDUP | BAM_FQCFAIL;
    htsFile *input = NULL;
    sam_hdr_t *header = NULL;
    faidx_t *fai = NULL;
    bam1_t *record = NULL;
    char *contig_sequence = NULL;
    hts_pos_t contig_length = 0;
    int cached_tid = -1;
    int previous_tid = -1;
    hts_pos_t previous_pos = -1;
    int status = -1;
    int read_status;

    input = hts_open(opt->input, "r");
    if (input == NULL) {
        fprintf(stderr, "oxoscope: cannot open input '%s': %s\n",
                opt->input, strerror(errno));
        goto done;
    }
    const htsFormat *format = hts_get_format(input);
    if (format == NULL || (format->format != bam && format->format != cram)) {
        fprintf(stderr, "oxoscope: unsupported input '%s'; version 1 accepts BAM or CRAM\n",
                opt->input);
        goto done;
    }
    if (hts_set_threads(input, opt->threads) < 0) {
        fprintf(stderr, "oxoscope: failed to configure %d HTSlib decoding threads\n",
                opt->threads);
        goto done;
    }
    if (hts_set_fai_filename(input, opt->reference) < 0) {
        fprintf(stderr, "oxoscope: failed to configure reference '%s' for input decoding\n",
                opt->reference);
        goto done;
    }
    header = sam_hdr_read(input);
    if (header == NULL) {
        fprintf(stderr, "oxoscope: failed to read alignment header from '%s'\n", opt->input);
        goto done;
    }
    if (check_header_sort(header) < 0) goto done;

    fai = fai_load3(opt->reference, NULL, NULL, 0);
    if (fai == NULL) {
        fprintf(stderr, "oxoscope: cannot load reference FASTA/index '%s' "
                        "(an existing .fai is required)\n", opt->reference);
        goto done;
    }
    if (check_reference(header, fai, opt->reference) < 0) goto done;

    record = bam_init1();
    if (record == NULL) {
        fprintf(stderr, "oxoscope: out of memory allocating alignment record\n");
        goto done;
    }

    while ((read_status = sam_read1(input, header, record)) >= 0) {
        int tid = record->core.tid;
        hts_pos_t pos = record->core.pos;
        ++stats->records_read;

        if ((record->core.flag & BAM_FUNMAP) == 0 && tid >= 0) {
            if (tid < previous_tid || (tid == previous_tid && pos < previous_pos)) {
                fprintf(stderr, "oxoscope: input is not coordinate sorted at read '%s' "
                                "(%s:%" PRId64 ")\n",
                        bam_get_qname(record), sam_hdr_tid2name(header, tid),
                        (int64_t)pos + 1);
                goto done;
            }
            previous_tid = tid;
            previous_pos = pos;
        }

        if ((record->core.flag & excluded) != 0 ||
            (record->core.qual == MAPQ_UNAVAILABLE && !opt->include_mapq_255) ||
            record->core.qual < opt->mapq || record->core.l_qseq == 0)
            continue;
        ++stats->records_passing;

        if (cached_tid != tid) {
            const char *name = sam_hdr_tid2name(header, tid);
            hts_pos_t expected = sam_hdr_tid2len(header, tid);

            free(contig_sequence);
            contig_sequence = faidx_fetch_seq64(fai, name, 0, expected - 1,
                                                &contig_length);
            if (contig_sequence == NULL || contig_length != expected) {
                fprintf(stderr, "oxoscope: failed to fetch complete reference contig '%s' "
                                "from '%s'\n", name, opt->reference);
                goto done;
            }
            cached_tid = tid;
        }
        if (scan_record(record, contig_sequence, contig_length,
                        opt->baseq, stats) < 0)
            goto done;
    }
    if (read_status < -1) {
        fprintf(stderr, "oxoscope: decoding error while reading '%s'\n", opt->input);
        goto done;
    }
    status = 0;

done:
    free(contig_sequence);
    bam_destroy1(record);
    fai_destroy(fai);
    sam_hdr_destroy(header);
    if (input != NULL && hts_close(input) < 0) {
        fprintf(stderr, "oxoscope: error closing input '%s'\n", opt->input);
        status = -1;
    }
    return status;
}

static void format_count(uint64_t value, char output[32])
{
    char reversed[32];
    size_t length = 0;
    size_t digits = 0;

    do {
        if (digits != 0 && digits % 3 == 0) reversed[length++] = ',';
        reversed[length++] = (char)('0' + value % 10);
        value /= 10;
        ++digits;
    } while (value != 0);

    for (size_t i = 0; i < length; ++i) output[i] = reversed[length - i - 1];
    output[length] = '\0';
}

typedef struct {
    const char *class_name;
    char substitutions[32];
    char opportunities[32];
    char rate[32];
} table_row_t;

static void print_spaces(int count)
{
    for (int i = 0; i < count; ++i) putchar(' ');
}

static void print_results(const stats_t *stats)
{
    static const int display_order[NCLASS] = {3, 0, 2, 4, 1, 5};
    double rates[NCLASS];
    uint64_t opportunities[NCLASS];
    table_row_t rows[NCLASS];
    uint64_t oxo_substitutions = stats->substitutions[3];
    uint64_t background_substitutions = stats->substitutions[0] +
                                        stats->substitutions[2] +
                                        stats->substitutions[4];
    uint64_t background_opportunities = stats->opportunities_at * 2 +
                                        stats->opportunities_cg;
    uint64_t transition_substitutions = stats->substitutions[1] +
                                        stats->substitutions[5];
    uint64_t transition_opportunities = stats->opportunities_at +
                                        stats->opportunities_cg;
    uint64_t all_transversion_substitutions = oxo_substitutions +
                                              background_substitutions;
    double oxo_rate = 0.0;
    double background_rate = 0.0;
    double transition_rate = 0.0;
    char read_text[32];
    char analyzed_text[32];
    char bases_text[32];
    char clean_text[32];
    uint64_t clean_substitutions = 0;
    double analyzed_percent = stats->records_read == 0
                                  ? 0.0
                                  : 100.0 * (double)stats->records_passing /
                                    (double)stats->records_read;

    for (int i = 0; i < NCLASS; ++i) {
        opportunities[i] = i < 3 ? stats->opportunities_at
                                 : stats->opportunities_cg;
        rates[i] = opportunities[i] == 0 ? 0.0
                                         : (double)stats->substitutions[i] /
                                           (double)opportunities[i];
    }

    int class_width = (int)strlen("Substitutions") + 2;
    int substitutions_width = (int)strlen("Substitutions");
    int opportunities_width = (int)strlen("Opportunities");
    int rate_width = (int)strlen("Rate (%)");
    const int column_gap = 4;

    for (int row = 0; row < NCLASS; ++row) {
        int i = display_order[row];

        rows[row].class_name = class_names[i];
        format_count(stats->substitutions[i], rows[row].substitutions);
        format_count(opportunities[i], rows[row].opportunities);
        if (opportunities[i] == 0)
            snprintf(rows[row].rate, sizeof(rows[row].rate), "NA");
        else
            snprintf(rows[row].rate, sizeof(rows[row].rate), "%.5f", rates[i] * 100.0);

        if ((int)strlen(rows[row].class_name) > class_width)
            class_width = (int)strlen(rows[row].class_name);
        if ((int)strlen(rows[row].substitutions) > substitutions_width)
            substitutions_width = (int)strlen(rows[row].substitutions);
        if ((int)strlen(rows[row].opportunities) > opportunities_width)
            opportunities_width = (int)strlen(rows[row].opportunities);
        if ((int)strlen(rows[row].rate) > rate_width)
            rate_width = (int)strlen(rows[row].rate);
    }

    int table_width = class_width + substitutions_width + opportunities_width +
                      rate_width + 2 * column_gap;
    printf("Substitution burden\n\n");
    printf("%-*s%*s", class_width, "Class", substitutions_width, "Substitutions");
    print_spaces(column_gap);
    printf("%*s", opportunities_width, "Opportunities");
    print_spaces(column_gap);
    printf("%*s\n", rate_width, "Rate (%)");
    for (int i = 0; i < table_width; ++i) putchar('-');
    putchar('\n');
    for (int row = 0; row < NCLASS; ++row) {
        printf("%-*s%*s", class_width, rows[row].class_name,
               substitutions_width, rows[row].substitutions);
        print_spaces(column_gap);
        printf("%*s", opportunities_width, rows[row].opportunities);
        print_spaces(column_gap);
        printf("%*s\n", rate_width, rows[row].rate);
        if (row == 0 || row == 3) putchar('\n');
    }
    for (int i = 0; i < table_width; ++i) putchar('-');
    putchar('\n');

    if (stats->opportunities_cg != 0)
        oxo_rate = (double)oxo_substitutions / (double)stats->opportunities_cg;
    if (background_opportunities != 0)
        background_rate = (double)background_substitutions /
                          (double)background_opportunities;
    if (transition_opportunities != 0)
        transition_rate = (double)transition_substitutions /
                          (double)transition_opportunities;

    printf("\nSummary\n\n");
    if (stats->opportunities_cg == 0)
        printf("%-19sNA (zero qualifying C/G opportunities)\n", "OxoG rate");
    else
        printf("%-19s%.5f%%\n", "OxoG rate", oxo_rate * 100.0);

    if (background_opportunities == 0)
        printf("%-19sNA (zero pooled opportunities)\n", "Other TV rate");
    else
        printf("%-19s%.5f%%\n", "Other TV rate", background_rate * 100.0);

    if (stats->opportunities_cg == 0 || background_opportunities == 0) {
        printf("%-19sNA (one or more rates have zero opportunities)\n",
               "OxoG enrichment");
    } else if (background_rate == 0.0) {
        if (oxo_rate == 0.0)
            printf("%-19sNA (OxoG and background rates are both zero)\n",
                   "OxoG enrichment");
        else
            printf("%-19sinfinite (background transversion rate is zero)\n",
                   "OxoG enrichment");
    } else {
        printf("%-19s%.2fx\n", "OxoG enrichment", oxo_rate / background_rate);
    }

    if (all_transversion_substitutions == 0)
        printf("%-19sNA (zero observed transversions)\n", "OxoG share of TV");
    else
        printf("%-19s%.2f%%\n", "OxoG share of TV",
               100.0 * (double)oxo_substitutions /
               (double)all_transversion_substitutions);

    if (transition_opportunities == 0 || transition_rate == 0.0 ||
        background_opportunities == 0 || stats->opportunities_cg == 0) {
        printf("%-19sNA (transition rate is zero or an aggregate rate has "
               "zero opportunities)\n", "Rate composition");
    } else {
        printf("%-19s%.2f : %.2f : %.2f\n", "Rate composition", 1.0,
               background_rate / transition_rate, oxo_rate / transition_rate);
    }

    format_count(stats->records_read, read_text);
    format_count(stats->records_passing, analyzed_text);
    format_count(stats->observations, bases_text);
    for (int i = 0; i < NCLASS; ++i) clean_substitutions += stats->substitutions[i];
    format_count(clean_substitutions, clean_text);
    printf("\nProcessing report\n\n");
    printf("%s alignments read; %s analyzed (%.2f%%).\n", read_text,
           analyzed_text, analyzed_percent);
    printf("%s qualifying bases; %s clean substitutions.\n", bases_text,
           clean_text);
}

int main(int argc, char **argv)
{
    options_t options;
    stats_t stats = {0};
    const char *loaded_htslib_version = hts_version();

    if (loaded_htslib_version == NULL ||
        strcmp(OXOSCOPE_HTSLIB_VERSION, loaded_htslib_version) != 0) {
        fprintf(stderr, "oxoscope: HTSlib version mismatch: built against %s, loaded %s\n",
                OXOSCOPE_HTSLIB_VERSION,
                loaded_htslib_version != NULL ? loaded_htslib_version : "(unknown)");
        fprintf(stderr, "oxoscope: ensure the intended HTSlib is selected by the dynamic "
                        "loader (for example, set LD_LIBRARY_PATH on Linux)\n");
        return EXIT_FAILURE;
    }
    if (parse_options(argc, argv, &options) < 0) return EXIT_FAILURE;
    if (process(&options, &stats) < 0) return EXIT_FAILURE;
    print_results(&stats);
    return EXIT_SUCCESS;
}
