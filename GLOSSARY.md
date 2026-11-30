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
A stack's home for its service data, kept outside the live checkout so no git operation can reach it. It holds what the services did with your intent; nothing in it is edited by hand.
_Avoid_: appdata dir, volume

**Secret**:
A credential, key, token, or real LAN/WAN address that must not be published.

**Private config**:
Hand-authored config that must not be published, because it is or contains a secret (e.g. a reverse-proxy conf holding a LAN address). It is intent, like tracked config, and has its own home, apart from both the checkout and the data directory.
_Avoid_: secrets file (a private config file is mostly not secret)
