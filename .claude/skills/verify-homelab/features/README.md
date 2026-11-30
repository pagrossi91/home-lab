# Homelab verification map

This directory is the maintained source for verifying what the homelab does for
the people who use it. Read the index, then use the matching feature file as the
recipe. The harness is `.claude/skills/verify-homelab/scripts/verify-homelab.sh`
(called `verify-homelab.sh` below).

## Baseline preconditions

- The Unraid array is started and `verify-homelab.sh doctor` passes.
- The change under test is already applied by the user. This map never applies,
  restarts, or recreates anything.
- The Pi's Pi-hole is the LAN's other DNS server. It is out of scope here and
  must never be taken down while Unraid's is.

## Driving conventions

- Every step is read-only: `GET` requests, `dig`, `docker inspect`, and
  validators that only parse (`check_config`, `nginx -t`).
- Hit services on `127.0.0.1:<host port>` from the Unraid host. Never put the
  real LAN IP or DuckDNS hostname in a command you record; use `<LAN_IP>` or
  `yourdomain.duckdns.org` in notes.
- Run `fleet` with every targeted check. Address collisions break unrelated
  containers.

## Proof and skip reporting

- Quote the run's `summary.txt` and the relevant `OK`/`FAIL` lines, with the
  evidence directory path.
- A step that needs auth (HA token, *arr API key) or a restart is reported as
  not verified, with the reason. Do not substitute a ping for it.
- Never record secrets in evidence: no `.env` values, tokens, or API keys.

## Feature entry contract

Each feature file has an H1 title and one paragraph, then four H2s in order:
`Sub-features`, `How to get to it (user POV)`, `Driving it with verify-homelab.sh`,
`Gotchas`.

## Features

- [Stacks and fixed addresses](./fleet.md): every declared container running, healthy, on its fixed IPs.
- [Web services](./web-services.md): each web UI and API answers on its host port.
- [LAN DNS](./dns.md): Pi-hole resolves, blocks ads, and has a healthy encrypted upstream.
- [Home Assistant config](./home-assistant.md): HA accepts the tracked YAML, and the automations panel loads.
- [Reverse proxy](./reverse-proxy.md): SWAG's nginx config is valid and it serves on 80/443.
