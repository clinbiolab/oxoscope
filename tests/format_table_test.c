#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define main oxoscope_hidden_main
#include "../oxoscope.c"
#undef main

int main(void)
{
    static const char *const max_text = "18,446,744,073,709,551,615";
    char formatted[32];
    stats_t stats = {0};

    format_count(UINT64_MAX, formatted);
    if (strcmp(formatted, max_text) != 0) return 1;

    stats.substitutions[3] = UINT64_MAX;
    stats.opportunities_cg = UINT64_MAX;
    stats.observations = UINT64_MAX;
    stats.records_read = 1;
    stats.records_passing = 1;
    print_results(&stats);
    return 0;
}
