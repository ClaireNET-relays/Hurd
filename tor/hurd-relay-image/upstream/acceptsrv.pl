#!/usr/bin/perl
# acceptsrv.pl PORT MODE SECS [DELAY]  — MODE nb: select + non-blocking accept (like accept4srv)
#   blk: blocking listener; sleep DELAY s first so connections queue (and get reset), then accept
use strict; use Socket; use Fcntl; use Errno;
my ($port, $mode, $secs, $delay) = @ARGV; $delay //= 0;
socket(my $l, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
setsockopt($l, SOL_SOCKET, SO_REUSEADDR, 1);
bind($l, sockaddr_in($port, INADDR_ANY)) or die "bind: $!"; listen($l, 64) or die "listen: $!";
$| = 1; print "listening on $port mode=$mode\n";
my ($ok, $err, $spins, %e) = (0, 0, 0); my $end = time + $secs;
if ($mode eq 'nb') {
	fcntl($l, F_SETFL, fcntl($l, F_GETFL, 0) | O_NONBLOCK);
	my $rin = ''; vec($rin, fileno($l), 1) = 1;
	while (time < $end) {
		next if select(my $rout = $rin, undef, undef, 0.5) <= 0;
		if (accept(my $c, $l)) { $ok++; close $c; $spins = 0; next }
		if ($!{EAGAIN}) { die "SPIN: readable but EAGAIN x100\n" if ++$spins > 100; next }
		$err++; $e{(0+$!)." ($!)"}++; die "SPIN: same error x100\n" if ++$spins > 100;
	}
} else {
	sleep $delay;
	local $SIG{ALRM} = sub {};
	while (time < $end) {
		alarm 3; my $r = accept(my $c, $l); my $en = 0+$!; alarm 0;
		if ($r) { $ok++; close $c; next }
		last if $!{EINTR};	# nothing left in the queue
		$err++; $e{"$en ($!)"}++;
	}
}
print "accepted $ok, errors $err\n"; print "  $_ x$e{$_}\n" for sort keys %e;
