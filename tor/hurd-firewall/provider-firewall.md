# ClaireHurd — provider firewall rules

GNU/Hurd (Debian hurd-amd64) has no packet filter: no npf, pf or iptables,
and the old `eth-filter` translator is gone from the `hurd` package. The
default-deny that `npf.conf` gives the NetBSD relays has to be set at the
provider's network firewall (oVirt / hosting panel), if they offer one.
These rules mirror `npf.conf.sample`.

## Inbound (default: drop)

| # | Proto | Dest port | Notes |
|---|-------|-----------|-------|
| 1 | TCP   | 22        | SSH (restrict source to your own IPs if the panel allows) |
| 2 | TCP   | 9001      | Tor ORPort |
| 3 | ICMP  | type 8    | echo request (ping) |
| 4 | ICMP  | type 3    | destination unreachable (path-MTU discovery) |
| 5 | ICMP  | type 11   | time exceeded |
| 6 | any   | any       | replies to outbound connections (stateful/established) |
| 7 | ICMPv6| all       | only if the VPS has IPv6 (neighbour discovery, PMTU) |
| — | any   | any       | **drop** |

If the provider firewall is stateless, rule 6 becomes: TCP to ports
1024–65535 without SYN-only (or simply TCP 1024–65535), plus UDP from port 53
(DNS) and 123 (NTP) and, if the VPS uses DHCP, UDP 67 → 68.

## Outbound

Allow all. Tor connects to relays on any port.

## Without a provider firewall

If there is no panel firewall, the box itself exposes only what listens.
In testing (Debian GNU/Hurd 20260314 + tor 0.4.9.16, this torrc):

- TCP 22 (sshd) and 9001 (Tor ORPort): public, as intended
- TCP 9051 (ControlPort): 127.0.0.1 only
- syslogd runs with `--no-forward` and accepts no network messages

Closed ports answer with a TCP RST rather than silently dropping. That gives
nothing away to an outside scanner beyond what the ORPort already does.
Re-check after installing anything new: run `audit-listeners.pl` on the box,
and `nmap -Pn -p- <ip>` from outside.
