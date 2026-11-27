#!/usr/bin/env perl
use strict;
use warnings;

my $binary = shift // die "usage: inspect-binary.pl BINARY\n";
sub readelf {
    open my $fh, '-|', 'readelf', '-W', @_, $binary or die "readelf: $!\n";
    local $/;
    my $output = <$fh>;
    close $fh or die "readelf failed\n";
    return $output;
}
my $header = readelf('-h');
$header =~ /Machine:\s+Advanced Micro Devices X86-64/ or die "Expected x86-64 ELF\n";
my $dynamic = readelf('-d');
$dynamic !~ /\((?:RPATH|RUNPATH)\)/ or die "Unexpected runtime library path\n";
my @needed = $dynamic =~ /\(NEEDED\).*?\[([^\]]+)\]/g;
grep($_ eq 'libc.so.6', @needed) or die "Expected dynamically linked glibc\n";
for my $library (@needed) {
    $library =~ /\A(?:libc\.so\.6|libm\.so\.6|libpthread\.so\.0|libdl\.so\.2|librt\.so\.1)\z/
        or die "Unexpected shared dependency: $library\n";
}
my @versions = readelf('--version-info') =~ /Name: (GLIBC_\S+)/g;
@versions or die "No GLIBC version requirements found\n";
for my $version (@versions) {
    $version =~ /\AGLIBC_(\d+)\.(\d+)(?:\.(\d+))?\z/
        or die "Unexpected GLIBC ABI requirement: $version\n";
    ($1 < 2 || ($1 == 2 && $2 <= 31)) or die "Exceeds GLIBC 2.31: $version\n";
}
print "Binary audit passed: GLIBC <= 2.31; shared dependencies: @needed\n";
