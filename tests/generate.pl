#!/usr/bin/env perl
use strict;
use warnings;
use File::Spec;

# Only lengths, positions and numeric substitutions are stored in this recipe.
# Reference/read sequences are constructed in the caller's temporary directory.
my $directory = shift // die "usage: generate.pl TEMPORARY_DIRECTORY\n";
-d $directory or die "Missing temporary directory\n";
my @base = (undef, 'A', 'C', 'G', 'T', 'N');

sub sequence {
    my ($length, $edits) = @_;
    my $text = $base[1] x $length;
    for my $edit (split /,/, $edits // '') {
        my ($position, $code) = split /:/, $edit;
        substr($text, $position - 1, 1) = $base[$code];
    }
    return $text;
}
sub output {
    my ($name) = @_;
    open my $fh, '>', File::Spec->catfile($directory, $name) or die "$name: $!\n";
    return $fh;
}
sub header {
    my ($name, $order) = @_;
    $order //= 'coordinate';
    my $fh = output("$name.sam");
    print {$fh} "\@HD\tVN:1.6\tSO:$order\n\@SQ\tSN:chr1\tLN:500\n";
    return $fh;
}
sub record {
    my ($fh, $name, $flags, $pos, $mapq, $cigar, $length, $edits, $lowq) = @_;
    $lowq //= 0;
    my $seq = $length ? sequence($length, $edits) : '*';
    my $qual = $length && $lowq != -1 ? 'I' x $length : '*';
    substr($qual, $lowq - 1, 1) = '!' if $lowq > 0;
    print {$fh} join("\t", $name, $flags, $pos ? 'chr1' : '*', $pos,
                    $mapq, $cigar, '*', 0, 0, $seq, $qual), "\n";
}

my @substitutions = (2, 3, 3, 2, 4, 1, 1, 4, 3, 2, 4, 1);
sub main_cases {
    my ($fh) = @_;
    for my $i (1 .. 12) {
        record($fh, sprintf('r%02d', $i), 0, 10*$i-9, 60, '5M', 5,
               '3:' . $substitutions[$i-1]);
    }
    record($fh, 'adjacent', 0, 121, 60, '6M', 6, '3:2,4:2');
    record($fh, 'insertion', 0, 131, 60, '3M1I3M', 7, '4:4,5:2');
    record($fh, 'deletion', 0, 141, 60, '3M1D3M', 6, '3:4,4:3');
    record($fh, 'boundary', 0, 151, 60, '5M', 5, '1:2,5:2');
    record($fh, 'lowbaseq', 0, 161, 60, '5M', 5, '3:2', 3);
    record($fh, 'ambread', 0, 171, 60, '5M', 5, '3:5');
    record($fh, 'ambref', 0, 181, 60, '5M', 5);
    record($fh, 'softclip', 0, 191, 60, '2S5M2S', 9, '1:4,2:4,5:2,8:3,9:3');
    record($fh, 'skip', 0, 201, 60, '3M2N3M', 6, '3:2,4:2');
    record($fh, 'padding', 0, 211, 60, '3M1P3M', 6, '3:2,4:2');
    record($fh, 'missingqual', 0, 221, 60, '5M', 5, '3:2', -1);
    record($fh, 'eqx', 0, 231, 60, '2=1X2=', 5, '3:3');
    record($fh, 'lowmapq', 0, 241, 29, '5M', 5, '3:2');
    my @flags = (1024, 256, 2048, 512);
    my @names = qw(duplicate secondary supplementary qcfail);
    for my $i (0 .. 3) {
        record($fh, $names[$i], $flags[$i], 251+10*$i, 60, '5M', 5, '3:2');
    }
    record($fh, 'unavailablemapq', 0, 291, 255, '5M', 5, '3:2');
    record($fh, 'unmapped', 4, 0, 0, '*', 5);
}

my $fh = output('ref.fa');
print {$fh} ">chr1\n", sequence(500,
    '13:4,33:4,53:4,63:2,73:3,83:2,93:3,103:2,113:3,133:2,143:3,183:5,312:2,313:2,314:2'), "\n";
close $fh or die $!;
$fh = output('wrong.fa');
print {$fh} ">chr1\n", sequence(499), "\n";
close $fh or die $!;
$fh = header('cases'); main_cases($fh); close $fh or die $!;
$fh = header('queryname', 'queryname'); main_cases($fh); close $fh or die $!;

$fh = header('opportunities');
record($fh, 'short1', 0, 301, 60, '1M', 1);
record($fh, 'short2', 0, 302, 60, '2M', 2);
record($fh, 'allat', 0, 305, 61, '5M', 5);
record($fh, 'allcg', 0, 311, 61, '5M', 5, '2:2,3:2,4:2');
record($fh, 'isolated2', 0, 321, 61, '5M', 5, '3:2');
record($fh, 'badleft', 0, 331, 60, '5M', 5, '3:2', 2);
record($fh, 'badright', 0, 341, 60, '5M', 5, '3:2', 4);
record($fh, 'adjacent2', 0, 351, 60, '6M', 6, '3:2,4:2');
record($fh, 'insertion2', 0, 361, 61, '3M1I3M', 7, '4:4');
record($fh, 'deletion2', 0, 371, 61, '3M1D3M', 6);
record($fh, 'softclip2', 0, 381, 61, '2S5M2S', 9, '1:4,2:4,8:3,9:3');
record($fh, 'eqx2', 0, 391, 61, '2=1X2=', 5, '3:2');
record($fh, 'skip2', 0, 401, 61, '3M2N3M', 6);
record($fh, 'padding2', 0, 411, 61, '3M1P3M', 6);
record($fh, 'hardclip2', 0, 421, 61, '2H5M2H', 5);
close $fh or die $!;

$fh = header('mapq');
record($fh, 'availablemapq', 0, 431, 254, '5M', 5, '3:2');
record($fh, 'unavailablemapq', 0, 441, 255, '5M', 5, '3:2');
close $fh or die $!;
$fh = header('seq');
record($fh, 'storedseq', 0, 451, 60, '5M', 5, '3:2');
record($fh, 'missingseq', 0, 461, 60, '5M', 0);
close $fh or die $!;
$fh = header('empty'); close $fh or die $!;
$fh = header('unsorted');
record($fh, 'later', 0, 20, 60, '5M', 5);
record($fh, 'earlier', 0, 10, 60, '5M', 5);
close $fh or die $!;
$fh = header('comma');
record($fh, "comma$_", 0, 1, 60, '5M', 5, '3:2') for 1 .. 1001;
close $fh or die $!;

# Multiple BGZF blocks / CRAM slices, all six substitution classes.
# Simple CIGARs avoid CRAM canonicalization of padding and =/X operations.
$fh = header('portable');
for my $i (1 .. 12) {
    for my $j (1 .. 1024) {
        record($fh, "portable${i}_$j", 0, 10*$i-9, 60, '5M', 5,
               '3:' . $substitutions[$i-1]);
    }
}
close $fh or die $!;
