---
name: add-service
description: Checklist for adding a container or service to one of the four stacks, or changing how one is wired up - a new .env key, a .gitignore allow rule for its config, a fixed container address, or a changed Docker network, subnet or ip_range.
---

# Adding or changing a service

The rules behind these steps are in CLAUDE.md (§0 production checkout, §1
secrets, §2 `.gitignore`, §4 stacks); this is how to apply them.

## Where each file is edited

Tracked files (compose files, `.env.example`, `.gitignore`) are edited in the
branch's worktree. `.env` files are git-ignored, so they exist only in the live
checkout, `/mnt/user/appdata/homelab/<stack>/.env`, and on the Pi in
`~/homelab/network-services/.env`. Editing one is a change to the running
server, which git never sees, so say so when you make it.

## 1. Environment variables

Before adding a variable, check whether one already holds the value. The camera
IPs were already in `amcrest_ip_*`, and a parallel `CAM_*` set would have been
one more place to forget to update.

Every `.env` has a tracked example beside it:

```
cloud/.env.example
homeassistant/.env.example
homeassistant/secure-remote-access/.env.example
media-services/.env.example
network-services/.env.example
network-services/pi-hole/piholeconfig.env.example
```

The example has the **same keys, same order, same comments** as the live file.
Carry real values through for anything non-secret (timezones, paths, UIDs,
Docker bridge IPs, service usernames, SMTP host/port): a template full of
`changeme` for things that never change is just friction. Replace only
credentials (`changeme-<what-it-is>`), real LAN/WAN addresses (`192.168.X.X`,
`yourdomain.duckdns.org`), and personal emails (`you@example.com`).

Add a key to both files in the same change, then check parity. Run this from
the worktree, with `<stack>` set to the stack directory:

```bash
# keys present live but missing from the example
comm -23 <(grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' /mnt/user/appdata/homelab/<stack>/.env | tr -d = | sort -u) \
         <(grep -oE '^[A-Za-z_][A-Za-z0-9_]*=' <stack>/.env.example | tr -d = | sort -u)
```

## 2. Publishing the service's config

A new service directory is ignored automatically. Allow-list a file only when it
is both **safe** (no secret, real address, or key material) and **necessary for
replication** (a restore needs it and the app can't rebuild it). Check CLAUDE.md
§2 → Never allow-list first.

Git does not descend into an excluded directory, so un-ignore each parent in
turn; a `!` rule under an ignored parent silently does nothing:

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

Put the rules in the stack's section of `.gitignore`, above the backstop block,
then confirm with `git check-ignore -v --no-index <path>`.

## 3. A fixed address on every network it joins

| Network | Fixed addresses | `ip_range` (automatic only) |
|---|---|---|
| `/16` networks (`172.18`–`172.22`) | `172.X.0.2`–`172.X.0.254` | `172.X.1.0/24` |
| `wg_network` (`172.31.0.0/24`) | `.2`–`.127` | `172.31.0.128/25` |

Pick a free `172.X.0.x` next to related services (leave gaps between groups)
and add `ipv4_address`, written the way its neighbours are:

- `network-services` and `media-services`: an `*_STATIC_IP` key in the `.env`
  and its `.env.example`. For `network-services`, add it to the Pi's `.env` as
  well, with the same value.
- `homeassistant` and `cloud`: a literal in the compose file.

A service without one still starts, from the range, but give it one anyway.

## 4. Changing a network

Compose does **not** notice a changed `ip_range` or subnet on an existing
network; it silently keeps the old one. Changing either needs a full Docker
Stacks Down/Up on Unraid (and `docker compose down`/`up` of `network-services`
on the Pi), then `docker network inspect` to confirm.

## 5. Deploying

Deploy from the live checkout once the branch is merged and pulled
(CLAUDE.md §0), never from the worktree.
