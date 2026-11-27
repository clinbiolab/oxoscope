#!/usr/bin/env perl
use strict;
use warnings;
use File::Find;

# Supplement the upstream LICENSE files with copyright/license headers from
# implementation files and public headers, including their other contributors.
# Never visit upstream test-data directories or copy source sequences/fixtures.
my $root = shift // die "usage: collect-notices.pl HTSLIB_SOURCE\n";
my @files;
find({ no_chdir => 1, wanted => sub {
    if (-d $_ && /\/(?:\.git|test|tests|samples)\z/) { $File::Find::prune = 1; return; }
    push @files, $File::Find::name if -f $_ && /\.[ch]\z/;
}}, $root);
for my $file (sort @files) {
    open my $fh, '<', $file or die "$file: $!\n";
    my $header = '';
    while (my $line = <$fh>) {
        last if $line =~ /^\s*#/ && $header eq '';
        $header .= $line;
        last if $line =~ m{\*/};
    }
    close $fh or die $!;
    next unless $header =~ /copyright|permission|public domain/i;
    (my $relative = $file) =~ s/^\Q$root\E\/?//;
    print "===== $relative =====\n$header\n";
}
