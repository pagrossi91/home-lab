# homelab — conventions

Unraid server running four Docker Compose stacks: `cloud/`, `homeassistant/`,
`media-services/`, `network-services/`. This repo is **public**
(`github.com/pagrossi91/home-lab`). Treat every commit as a publication.

Two systems of record, and they are not the same thing:

| | Holds | Purpose |
|---|---|---|
| **This git repo** | Hand-authored configuration only | Documentation, history, portability |
| **Time Capsule backup** | Complete 1:1 server state, including every secret | Bare-metal restore |

If a file is needed to *rebuild* the server but must not be *published*, it
belongs in the backup and nowhere else. Never add something to git just because
a restore would want it.

**[UNRAID.md](UNRAID.md) is the source of truth for how the Unraid host is
configured** — boot script, plugins, User Scripts, persistence, anything you'd
need to rebuild it from a blank flash drive. When you change host
configuration, document it there, not in Claude's auto-memory: memory is
private to one machine's agent and isn't backed up with the repo.

---

## 0. This checkout is production

`/mnt/user/appdata/homelab` is not a development clone; it is the live
appdata. The stacks run from these directories, Compose Manager's array-stop
hook runs `compose stop` on them, and Docker Stacks Up deploys whatever is in
this working tree, uncommitted edits included. The Pi's `~/homelab` checkout is
live the same way.

Anything that rewrites the working tree changes files under running
containers, and git deletes every file the new commit doesn't track. A
`git pull` on 2026-10-08 deleted 2,982 files this way, the Recyclarr config
among them (#15).

- **Keep this checkout on `main`.** Never `git checkout` / `git switch` another
  branch here, and don't run `reset --hard`, `stash`, `clean`, `rebase`, or
  `restore .` in it.
- **Do branch work in a worktree beside it:**
  `git worktree add ../homelab-wt<issue#> -b <issue#>-<short-name> main`, then
  `git worktree remove ../homelab-wt<issue#>` once the branch is merged.
- **Never run `docker compose` in a worktree.** The Compose project name comes
  from the directory name (or the file's `name:`), so a worktree's
  `network-services/` *is* the live `network-services` project, and with no
  `.env` there its mount paths resolve wrong.
- **The live checkout moves only by `git pull --ff-only` after a merge.**
  First check what the pull would delete:

  ```bash
  git fetch origin
  git diff --name-only --no-renames --diff-filter=D HEAD origin/main
  ```

  If that lists a file a service still uses, copy it aside and put it back
  after the pull.

---

## 1. Never expose real WAN/LAN addresses or secrets

Real WAN hostnames, LAN IPs, credentials, API keys, and tokens must not appear
in tracked files. Hide them using the **first** method that works:

**1. `.env` (preferred).** The stack's gitignored `.env` holds the real value;
the tracked file references it. Works anywhere Compose or the app itself does
variable substitution.

```yaml
# homeassistant/docker-compose.yml  (tracked)
environment:
  FRIGATE_CAM_FRONT_DOOR_IP: ${amcrest_ip_frontdoorbell}

# homeassistant/.env  (gitignored)
amcrest_ip_frontdoorbell=192.168.X.X
```

Frigate substitutes any `FRIGATE_`-prefixed env var into its own `config.yml`,
so camera addresses stay out of the tracked Frigate config too. Before adding a
new variable, check whether one already holds the value — the camera IPs were
already in `amcrest_ip_*`, and a parallel `CAM_*` set would have been one more
place to forget to update.

**2. Secrets file.** For apps with a native secrets mechanism — Home Assistant's
`secrets.yaml` (gitignored) referenced via `!secret`:

```yaml
# manual_automations.yaml  (tracked)
base_url: !secret ha_external_url
```

> ⚠️ **Never put `!secret` in a UI-managed file** — `automations.yaml`,
> `scripts.yaml`, or `scenes.yaml`. The HA config editor reads those with
> secrets *disabled* (`components/config/view.py` → `load_yaml` without a
> secrets object) so it can round-trip its own writes. A single `!secret` tag
> there makes the endpoint raise `Secrets not supported in this YAML file`, and
> the whole automations panel returns **HTTP 500** — while the automations
> themselves still load and run, so the failure looks unrelated to YAML.

Automations that need a secret go in a manually-managed file instead, wired up
as a second labelled automation set:

```yaml
# configuration.yaml  (tracked)
automation ui: !include automations.yaml            # UI editor owns this
automation manual: !include manual_automations.yaml # !secret works here
```

Manual automations load through the normal config path, where `!secret`
resolves. The trade-off is that they are read-only in the UI — edit them in the
file. Keep each automation's `id:` when moving it between files; the entity
registry is keyed on `id`, so the `entity_id` survives the move.

**3. Obfuscate.** Only when the file supports neither — e.g. plain TOML that has
no substitution. Replace with a placeholder and say where the real value lives:

```toml
# dnscrypt-proxy.toml — stamp base64-encodes the real DuckDNS hostname
# [static.'self-hosted']
#   stamp = 'sdns://REDACTED'
```

Use `192.168.X.X`, `<LAN_IP>`, or `yourdomain.duckdns.org` in docs and examples.

**Not secret, keep them readable:** Docker bridge addresses (`172.18`–`172.22`
and `172.31.0.0/24`, see §4) and container names (`mosquitto-mqtt`,
`sonarr`). They describe internal topology, reveal nothing about the network,
and the config is unreadable without them.

### `.env.example` files

Every `.env` has a tracked `.env.example` beside it — that pairing is what makes
the repo replicable:

```
cloud/.env.example
homeassistant/.env.example
homeassistant/secure-remote-access/.env.example
media-services/.env.example
network-services/.env.example
network-services/pi-hole/piholeconfig.env.example
```

Rules for an example file: **same keys, same order, same comments** as the live
file. Carry real values through for anything non-secret (timezones, paths,
UIDs, Docker bridge IPs, service usernames, SMTP host/port) — a template full of
`changeme` for things that never change is just friction. Replace only
credentials (`changeme-<what-it-is>`), real LAN/WAN addresses (`192.168.X.X`,
`yourdomain.duckdns.org`), and personal emails (`you@example.com`).

When you add a key to a `.env`, add it to the example in the same edit. To
verify parity and catch a live value that slipped into a template:

```bash
# keys present live but missing from the example
comm -23 <(grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' .env      | tr -d = | sort -u) \
         <(grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' .env.example | tr -d = | sort -u)
```

---

## 2. `.gitignore` is deny-by-default

The root pattern is `/*`. **Nothing is tracked unless explicitly allow-listed.**
A new service directory is ignored the moment it appears — that is the intended
behaviour, not a bug to fix.

To publish a file from a new service, add a `!` rule, and only when it is both
**safe** (contains no secret, real address, or key material) and **necessary for
replication** (a restore genuinely needs it, and it is not reconstructible from
the app itself).

Allow-listing a nested path requires un-ignoring each parent directory — git
does not descend into an excluded directory, so a `!` rule under an ignored
parent silently does nothing:

```gitignore
network-services/*
!network-services/dnscrypt/
network-services/dnscrypt/*
!network-services/dnscrypt/proxy/
network-services/dnscrypt/proxy/*
!network-services/dnscrypt/proxy/config/
network-services/dnscrypt/proxy/config/*
!network-services/dnscrypt/proxy/config/dnscrypt-proxy.toml
```

The backstop block at the bottom of `.gitignore` (secrets, `*.db`, archives,
logs, `MediaCover/`) is re-asserted **last** so no `!` rule above can override
it. Git applies the last matching pattern. Do not add `!` rules below it.

### Never allow-list

Service data directories wholesale. `*arr` `config.xml` (holds `<ApiKey>`),
`sabnzbd.ini`, `recyclarr.yml`, Overseerr/Seerr `settings.json`, anything under
`network-services/wireguard/`, HA `.storage/`, and HACS-managed
`custom_components/` + `www/community/` (reinstalled by HACS; ~3,000 files of
pure bloat).

### Before committing

```bash
git status                                   # nothing unexpected staged
git ls-files                                 # a few dozen files; hundreds means a data dir slipped in
git check-ignore -v --no-index <path>        # confirm a path is covered
```

`git check-ignore` skips already-tracked files unless you pass `--no-index` —
without it a tracked secret looks clean.

**Branches** are named `<issue#>-<short-name>` (e.g. `1-fixed-container-ips`)
so each one traces back to its issue, and are checked out in a worktree, never
in the live checkout (§0). Reference the issue in the PR body
(`Closes #1`) so merging closes it.

---

## 3. Backups live in Unraid, not here

The backup job is a **User Scripts** plugin entry, scheduled **weekly**
(Sundays 04:30 via `/etc/cron.weekly`):

```
/boot/config/plugins/user.scripts/scripts/Backup to Time Capsule/script
/boot/config/plugins/user.scripts/schedule.json          # frequency: weekly
/boot/config/homelab-backup.conf                         # real LAN target, chmod 600
```

This is deliberately **not** mirrored into the repo — the plugin owns it, and
`/boot` is itself backed up. Do not re-add `backup_script.sh` here.

Change the schedule in the Unraid UI. If editing `schedule.json` by hand, also
copy it to `/tmp/user.scripts/schedule.json` — the runtime reads the cached copy
and only refreshes it when missing.

**What it backs up** (the bar: everything needed to rebuild the configuration
as it was; not history, logs, caches, or anything an app re-downloads):

```
<TC share>/
├── unraid-backups/
│   ├── usb-config/           /boot
│   ├── appdata/              /mnt/user/appdata, minus excludes
│   ├── immich-db/            newest nightly Immich dump (its Postgres is on
│   │                         the array, outside appdata)
│   ├── permissions.txt.gz    mode/uid/gid of every appdata file
│   └── _versions/<date>/     files replaced or deleted, kept 30 days
└── rpi3-backups/
    ├── network-services/     the Pi's ~/homelab/network-services, pulled over
    │                         SSH as rpi3 (read-only on the Pi)
    ├── permissions.txt.gz
    └── _versions/<date>/
```

Excluded: `.git`, `MediaCover/`, logs, Plex cache/transcodes, Immich ML cache,
Pi-hole's query log (`pihole-FTL.db`), its compiled blocklists (`gravity*.db`,
`listsCache/`; subscriptions and allow/deny lists are kept in
`gravity_backups/`, and `pihole -g` rebuilds the rest), and Home Assistant
history (`mariadb-ha/`, InfluxDB's `engine/`; InfluxDB's users, buckets and
tokens are kept). Plex `Metadata/` and `Plug-in Support/` are **kept**: the
latter holds watch history and is not regenerable. On the Pi, `swag/` is also
skipped (a copy of Unraid's).

**Restoring permissions:** the share keeps neither modes nor owners, so a
restored WireGuard or SWAG key would come back world-readable. After copying
files back, run from `/mnt/user/appdata` (Unraid) or `/home/rpi3` (Pi, with
sudo):

```bash
zcat <backup>/permissions.txt.gz | while read -r m u g p; do
  [ -e "$p" ] && chown -h "$u:$g" "$p" && chmod "$m" "$p"; done
```

rsync runs with `--modify-window=1`: the Time Capsule keeps whole-second
timestamps, and without it every file looks changed each week.

**Transport:** the Time Capsule runs its own Samba server (since 2026-09), so
it is mounted `vers=3.1.1,seal`: password-authenticated and encrypted on the
wire. That Samba refuses SMBv1, so the old `vers=1.0,sec=none` mount fails with
`mount error(95)`. The share still holds every secret on the server; anyone
with its password or the disk itself has them all.

**DNS guard:** Unraid and the Pi are the LAN's only DNS servers. The script stops
`network-services` only while the Pi's Pi-hole answers (`PI_DNS_HOST` in
`homelab-backup.conf`), and a watchdog restarts it early if the Pi stops
answering. Never let both hosts' Pi-holes be down at once.

---

## 4. Stack conventions

`network-services` creates the SWAG network, so it starts first and stops last.
Order: **up** `network-services` → `cloud` → `homeassistant` → `media-services`;
**down** in reverse.

**Every container has a fixed address on every network it joins.** Docker
picks automatic addresses from the whole subnet unless told otherwise, so
sooner or later one lands on an address another container has fixed, and that
container fails with `Address already in use` (issue #1). So:

| Network | Fixed addresses | `ip_range` (automatic only) |
|---|---|---|
| `/16` networks (`172.18`–`172.22`) | `172.X.0.2`–`172.X.0.254` | `172.X.1.0/24` |
| `wg_network` (`172.31.0.0/24`) | `.2`–`.127` | `172.31.0.128/25` |

For a new service, pick a free `172.X.0.x` and add `ipv4_address`, written the
way its neighbours are: an `*_STATIC_IP` key in `network-services` and
`media-services` (add it to `.env.example` too; for `network-services`, to the
Pi's `.env` as well, same value), a literal in `homeassistant` and `cloud`.
Leave gaps between groups so related services can sit together. A service
without one still starts, from the range, but give it one anyway.

Compose does **not** notice a changed `ip_range` or subnet on an existing
network; it silently keeps the old one. Changing either needs a full Docker
Stacks Down/Up (and `docker compose down`/`up` of `network-services` on the
Pi), then `docker network inspect` to confirm.

The weekly backup runs with `STOP_STACKS=1`, so databases (Plex, `*arr` sqlite,
MariaDB, InfluxDB, Nextcloud) are copied with their stacks down. The exception is
`network-services`, which is copied live if the Pi's Pi-hole isn't answering (DNS
guard, §3). With `STOP_STACKS=0` everything is copied live.

---

## 5. Outstanding

A history rewrite is **pending**: earlier commits in the repo's history carry
service config files that predate this policy, plus ~1.6 GB of
Home Assistant backup tarballs. Untracking them stopped the bleeding; it did not
remove them from GitHub.

Sequence, in order — rotation first, because a force-push does not un-leak
anything already scraped:

1. Rotate every credential that ever appeared in a tracked file.
2. `git clone --mirror`, `git filter-repo --invert-paths` the offending paths.
3. `git push --force --mirror`, then re-clone anywhere else the repo exists.

The working rotation checklist is kept **out of this repo** — it names live
systems and belongs with the secrets, not next to them. Until step 3 lands,
assume anything committed before this policy is public.
