# LAN DNS

Unraid's Pi-hole answers DNS for the LAN, blocks listed ad domains, and forwards
through a healthy dnscrypt-proxy upstream. The Pi's Pi-hole is the second DNS
server and is out of scope here.

## Sub-features

- `dns-resolve` a public name resolves through Pi-hole.
- `dns-block` a blocklisted domain returns `0.0.0.0`.
- `dns-upstream` dnscrypt-proxy reports `healthy`.

## How to get to it (user POV)

- Every LAN device uses it as DNS. A broken Pi-hole shows up as "the internet is down".
- Pi-hole admin at `http://<LAN_IP>:81/admin/`.

## Driving it with verify-homelab.sh

Preconditions:

- `verify-homelab.sh doctor` passes.

- **Check DNS.** Run `verify-homelab.sh dns`. Three `OK` lines: `example.com resolves`,
  `doubleclick.net blocked (0.0.0.0)`, `dnscrypt-proxy healthy`.
- **By hand.** `dig +short @127.0.0.1 example.com` returns addresses;
  `dig +short @127.0.0.1 doubleclick.net` returns `0.0.0.0`.
- **Proof.** `dns.txt` and `summary.txt` in the run's evidence directory.

## Gotchas

- `dig` from the Unraid host to `127.0.0.1:53` proves Pi-hole works, not that LAN
  clients reach it (router DHCP hands out the DNS servers).
- `doubleclick.net` is blocked by the default adlist in
  `network-services/pi-hole/etc-pihole/adlists.list`. If the adlists change,
  pick another domain they block.
- nebula-sync copies Pi-hole settings between Unraid and the Pi. This check
  doesn't prove the two are in sync.
- Never stop Unraid's `network-services` to test failover unless the Pi's
  Pi-hole is confirmed answering (CLAUDE.md §3), and only when the user asks.
