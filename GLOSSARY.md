# Homelab

The configuration of a self-hosted server estate (an Unraid host and a Pi) running Docker Compose stacks, and the workflow by which changes to it are made.

## Checkouts

**Live checkout**:
A working tree that running stacks are deployed from: Unraid's `/mnt/user/appdata/homelab` and the Pi's `~/homelab`. Changing its files changes production.
_Avoid_: prod repo, main clone

## What a service needs

**Hand-authored config**:
Tracked config that only people edit; the app only reads it, so git is always current.
_Avoid_: static config

**App-editable config**:
Tracked config that the app can also write at runtime (e.g. Home Assistant's UI-managed files), so the live copy may be ahead of git.
_Avoid_: app-managed config, generated config

**Drift**:
The difference between the running copy of app-editable config and what git records.

**Service data**:
State an app owns and that is never tracked: databases, caches, internal stores.
_Avoid_: appdata (ambiguous with the Unraid share)

**Data directory**:
A stack's home for its service data, kept outside the live checkout so no git operation can reach it. It holds what the services did with your intent; people change it only through interventions.
_Avoid_: appdata dir, volume

**Intervention**:
A hand action on service data or a running container (lifting an IP ban, a restart, clearing a cache) that fixes the system's state without changing intent. It leaves no record in git; if it exposes a config mistake, the lasting fix is a change to tracked or private config.
_Avoid_: hotfix, manual change

**Secret**:
A credential, key, token, or real LAN/WAN address that must not be published.

**Private config**:
Hand-authored config that must not be published, because it is or contains a secret (e.g. a reverse-proxy conf holding a LAN address). It is intent, like tracked config, and lives in the private home.
_Avoid_: secrets file (a private config file is mostly not secret)

**Private home**:
The one place a host keeps its private config, beside the checkout and apart from both the checkout and the data directory. Each checkout finds its private home next to it.
_Avoid_: secrets dir, private repo (it is versioned, but never published)

**Value store**:
A stack's single file of named values, secret or not, in the private home. Tracked config refers to the values by name and never holds them itself.
_Avoid_: env file, secrets file

## Shipping a change

**Deploy**:
Bringing a host's live checkout and running stacks up to a newer commit on `main`. A merge approves it; a deploy carries it out on one host.
_Avoid_: release, pull (a pull is one step of a deploy)

**Last-known-good**:
The most recent commit that passed verification after being deployed on a given host. Each host has its own, and it covers config and image versions, not service data.
_Avoid_: stable, release, known-good tag

**Rollback**:
Returning a host to its last-known-good by adding commits that undo everything since, then deploying. History only moves forward.
_Avoid_: reset, revert (one revert commit is the tool, not the act)
