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
and `172.31.0.0/24`) and container names (`mosquitto-mqtt`,
`sonarr`). They describe internal topology, reveal nothing about the network,
and the config is unreadable without them.

### `.env.example` files

Every `.env` has a tracked `.env.example` beside it, with the same keys in the
same order and the same comments; that pairing is what makes the repo
replicable. Add a key to both in the same change. In the example, replace only
credentials, real LAN/WAN addresses, and personal emails. The `add-service`
skill has the full rules and a parity check.

---

## 2. `.gitignore` is deny-by-default

The root pattern is `/*`. **Nothing is tracked unless explicitly allow-listed.**
A new service directory is ignored the moment it appears — that is the intended
behaviour, not a bug to fix.

To publish a file from a new service, add a `!` rule, and only when it is both
**safe** (contains no secret, real address, or key material) and **necessary for
replication** (a restore genuinely needs it, and it is not reconstructible from
the app itself).

Allow-listing a nested path requires un-ignoring each parent directory: git
does not descend into an excluded directory, so a `!` rule under an ignored
parent silently does nothing (worked example in the `add-service` skill).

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

The weekly backup is the User Scripts entry **Backup to Time Capsule**, with its
real target in `/boot/config/homelab-backup.conf` (`chmod 600`). It is
deliberately **not** mirrored into the repo: the plugin owns it, and `/boot` is
itself backed up. Do not re-add `backup_script.sh` here.

The Time Capsule share holds every secret on the server; anyone with its
password or the disk itself has them all.

Unraid and the Pi are the LAN's only DNS servers. **Never let both hosts'
Pi-holes be down at once.** The backup and the stack scripts stop Unraid's
`network-services` only while the Pi's Pi-hole answers.

What the backup copies and excludes, how it mounts the share, and how to
restore (permissions included) are in
[UNRAID.md → Backup to Time Capsule](UNRAID.md#backup-to-time-capsule).

---

## 4. Stack conventions

`network-services` creates the SWAG network, so it starts first and stops last.
Order: **up** `network-services` → `cloud` → `homeassistant` → `media-services`;
**down** in reverse.

**Every container has a fixed address on every network it joins.** Docker
picks automatic addresses from the whole subnet unless told otherwise, so
sooner or later one lands on an address another container has fixed, and that
container fails with `Address already in use` (issue #1). Automatic addresses
come only from each network's separate `ip_range`. Compose does **not** notice
a changed `ip_range` or subnet on an existing network: it silently keeps the
old one. The address ranges, how each stack writes an address, and the
Down/Up a network change needs are in the `add-service` skill.

---

## 5. Published history is permanent

Commits before the deny-by-default `.gitignore` (`54e0cc0`, 2026-08) carry
service config files with credentials and real addresses, plus ~1.6 GB of
Home Assistant backup tarballs. **Treat all of it as public, for good.**

The history is **not** going to be rewritten (#16). GitHub keeps a
`refs/pull/<N>/head` ref for every pull request; a force-push can't move or
delete them, and each reaches the whole pre-policy history. A rewrite would
also mean hard-resetting the live checkouts (§0). The defence is rotation:
everything that was published has been rotated, so what history shows is dead.

- **A credential that reaches a commit is burned. Rotate it**; deleting or
  reverting the file leaves it readable through the PR refs.
- **What can't be rotated is accepted as known:** the DuckDNS hostname, LAN
  addresses and topology, account usernames. Depend on authentication, not on
  these staying secret.
- The concrete findings (which key, where it's used, rotated or accepted) live
  in `/mnt/user/appdata/ROTATION-CHECKLIST.md`: outside the repo, inside the
  backup (§3). Don't copy them into the repo or an issue.

---

## Agent skills

### Issue tracker

Issues live in this repo's GitHub Issues (`pagrossi91/home-lab`), driven with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default triage labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` plus `docs/adr/` at the repo root, created lazily. See `docs/agents/domain.md`.
