#!/usr/bin/perl
# audit-listeners.pl — list TCP ports accepting connections on an address.
# GNU/Hurd has no netstat/ss socket listing and nmap isn't packaged for
# hurd-amd64, so this does a plain connect() scan (about 20 s for all ports).
#
#   perl audit-listeners.pl <public-ip>   # expect: 22 9001
#   perl audit-listeners.pl 127.0.0.1     # expect: 22 9001 9051
#
# Every hit is re-probed three times. pfinet sometimes lets a socket connect
# to itself on an ephemeral port, which shows up as a one-off false positive.
use strict;
use warnings;
use IO::Socket::INET;

my $host = shift or die "usage: $0 <address>\n";
my $open = sub {
    my $s = IO::Socket::INET->new(PeerAddr => $host, PeerPort => $_[0],
                                  Proto => 'tcp', Timeout => 1);
    close $s if $s;
    return $s ? 1 : 0;
};
my @hits = grep { $open->($_) } 1 .. 65535;
my @real = grep { my $p = $_; 3 == grep { $open->($p) } 1 .. 3 } @hits;
print "$host open TCP: @real\n";
