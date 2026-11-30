---
name: verify-homelab
description: Read-only proof that the live homelab works after a change — every container in the four Compose stacks running on its fixed addresses, each web UI answering, Pi-hole resolving and blocking, and Home Assistant, SWAG and Frigate accepting their tracked config. Use after editing a docker-compose.yml, .env, HA YAML, SWAG or Frigate config, after a `git pull` on the live checkout, or whenever a service "seems down".
---

# Verify the homelab

The thing under test is production: `/mnt/user/appdata/homelab` on the Unraid
host, four Compose stacks that are always running. There is no dev instance and
no second copy. **This skill never launches, stops, restarts, or recreates
anything.** Every step reads state. If proving a change needs a restart, that
restart is the user's call: stop and ask, and never take both Pi-holes down at
once (CLAUDE.md §3).

All checks live in one helper, run from any directory:

```bash
.claude/skills/verify-homelab/scripts/verify-homelab.sh doctor          # one check
.claude/skills/verify-homelab/scripts/verify-homelab.sh fleet http      # several
.claude/skills/verify-homelab/scripts/verify-homelab.sh all             # doctor fleet http dns configs
```

It always reads the **live** checkout's compose files, never the current
directory, so running it from a worktree is safe. It exits `0` only if every
requested check passed, and prints `OK`/`FAIL` per item.

## Launch

None. The stacks start at array start via Compose Manager, in the order
`network-services` → `cloud` → `homeassistant` → `media-services`. "Ready"
means `doctor` passes and `fleet` shows every container running. A container
with a healthcheck is ready only at `health=healthy`, not `starting`.

If a change you are verifying has not been applied yet (compose edits need a
`docker compose up -d` in the live directory), report that and ask the user to
apply it. Do not apply it yourself, and never run `docker compose` in a
worktree: the project name comes from the directory, so a worktree's
`network-services/` *is* the live project with the wrong `.env`.

## Doctor

```bash
.claude/skills/verify-homelab/scripts/verify-homelab.sh doctor
```

Checks: Docker reachable; live checkout on `main` (notes uncommitted edits,
which Docker Stacks Up would deploy); each stack's `.env` present; containers
running at all (zero means the array is stopped); Unraid's Pi-hole answering
on `127.0.0.1:53`. Run it first, and again whenever anything looks off. A
failed doctor means the remaining checks are not worth reading.

## Drive

Each feature in [`features/`](features/README.md) maps to a helper check:

| Feature | Check |
|---|---|
| [Stacks and fixed addresses](features/fleet.md) | `fleet` |
| [Web services](features/web-services.md) | `http` |
| [LAN DNS](features/dns.md) | `dns` |
| [Home Assistant config](features/home-assistant.md) | `configs` (+ manual steps in the file) |
| [Reverse proxy](features/reverse-proxy.md) | `configs`, `http` |

Run the checks that match the change, plus `fleet`. A compose edit can strand an
unrelated container on a taken address (issue #1). After a `git pull` on the
live checkout, run `all`.

## Evidence

Every run writes to
`$HOMELAB_EVIDENCE_DIR` (default `/mnt/user/appdata/homelab-evidence`)
`/<UTC timestamp>-<checks>/`: one `<check>.txt` per check holding each OK/FAIL
line plus raw validator output (HA `check_config`, `nginx -t`), and
`summary.txt` with PASS/FAIL per check. Quote the summary and the relevant
lines, and give the directory path.

Proof standards:

- Prove the running state, not the file. A compose edit is proven by `fleet`
  showing the container on its new address, not by the YAML parsing.
- Show the change's effect and that nothing else broke: the targeted check,
  plus `fleet`.
- A 200 from a ping endpoint proves the process serves HTTP, nothing more. For
  a behavior change inside an app, follow the feature file's manual steps and
  name what you could not observe.
- Evidence must not contain secrets. The helper never saves `docker compose
  config` output (it embeds `.env`), only extracted container names and
  bridge addresses, which are not secret (CLAUDE.md §1). Don't add raw
  `config`, `docker inspect` env dumps, or API responses with tokens to it.
- The evidence directory is outside the repo, so it is never committed. Never
  copy it in.

## Cleanup

Nothing to tear down: no instance or process is started. Evidence directories
stay; they are the proof. Prune old ones only when the user asks:
`find /mnt/user/appdata/homelab-evidence -mindepth 1 -maxdepth 1 -mtime +30`
lists candidates.

## Helpers

- `scripts/verify-homelab.sh <check>...` — the only helper. Checks:
  `doctor fleet http dns configs all`. Env: `HOMELAB_EVIDENCE_DIR` overrides
  the evidence root. Endpoint list is `HTTP_ENDPOINTS` at the top of the
  script. When you add a service (see the `add-service` skill), add its
  unauthenticated health endpoint there and a line in the matching feature
  file.
