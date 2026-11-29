# Unraid host

How the Unraid server around these four stacks is set up: what lives on the
flash drive, the User Scripts that start, stop and back up the stacks, and how
to update the OS. Backup contents and restore steps are in
[Backup to Time Capsule](#backup-to-time-capsule).

Nothing on `/boot` is tracked here. It is backed up weekly to the Time Capsule
(`unraid-backups/usb-config/`) along with everything else.

---

## Layout

| Path | What |
|---|---|
| `/boot` | USB flash drive, FAT. Unraid config, plugins, User Scripts, the files below |
| `/mnt/user/appdata/homelab` | This repo, and Docker's appdata path (Settings → Docker) |
| `/mnt/user/appdata/<service>` | Service data, outside the repo |
| `/mnt/user/appdata/root-home` | Parts of `/root` that must survive a reboot, see [below](#root-is-a-ram-disk) |
| `/mnt/user/system/docker/docker.img` | Docker image file |

### Files on `/boot` that matter

| File | Purpose |
|---|---|
| `config/go` | Boot script. Starts the webGUI; installs the `gh` CLI from `config/gh/` (see FAT below); links the persistent parts of `/root` back in (see RAM disk below) |
| `config/homelab-backup.conf` | Real values for the backup: Time Capsule host/share/credentials, `PI_DNS_HOST`, `PI_SSH_USER`. `chmod 600`, never in git |
| `config/<device>.cred` | One login per device, `key=value` lines, `chmod 600`, never in git. `timecapsule.cred` (`username=`, `password=`; a `mount.cifs` credentials file), `router.cred` (`host=`, `username=`, `password=`: the ASUS admin login) |
| `config/pihole-device-names.hosts` | The Local DNS records *Pi-hole device names* last wrote, so it replaces only its own |
| `config/homelab-stacks.sh` | Shared stack functions, see [below](#shared-stack-functions) |
| `config/plugins/user.scripts/scripts/<name>/script` | Each User Script |
| `config/plugins/user.scripts/schedule.json` | User Scripts schedules |
| `config/ssh/root/` | Root's `~/.ssh` (symlinked) |

### `/boot` is FAT

- **No executable bit.** It is mounted `fmask=0177`, so every file is
  `rw-------`. Anything that must run is copied elsewhere first: `go` installs
  `gh` into `/usr/local/bin`, and User Scripts copies each script to `/tmp`.
- **No hard links.** ssh can't rewrite `~/.ssh/known_hosts` in place and logs
  `hostfile_replace_entries … Operation not permitted`. Harmless.
- **Edit with LF line endings.** A file saved with Windows CRLF breaks bash.

### Boot device

Unraid boots from the USB flash drive. 7.3 added **Internal Boot**
(Settings → Wizards), which moves `/boot` onto a formatted internal pool; it
was considered and declined (2026-10-18): it formats whole drives, the NVMe
holds appdata, and the weekly `/boot` backup already covers a flash failure.
Restoring onto a new stick also needs a license transfer
(Tools → Registration).

### `/root` is a RAM disk

`/` is rebuilt from the flash drive on every boot, so anything written under
`/root` is lost on reboot. What must persist lives in
`/mnt/nvme-cache/appdata/root-home/`, and `go` symlinks it back in at boot:

| `/root/…` | Holds |
|---|---|
| `.claude/` | Claude Code chat history, memory, credentials, settings |
| `.claude.json` | Claude Code global config |
| `.gitconfig` | Git commit identity, `safe.directory` for this repo |
| `.vscode-server/` | VS Code remote server and its extensions |

```bash
# end of /boot/config/go
for p in .claude .claude.json .gitconfig .vscode-server; do
  ln -sfn /mnt/nvme-cache/appdata/root-home/$p /root/$p
done
```

- The links dangle until the array starts; nothing uses them before then.
- They target the pool path, not `/mnt/user`, so the VS Code server's sockets
  and binaries skip the user-share layer. appdata is cache-only on
  `nvme-cache`, so it is the same directory. Renaming the pool means updating
  `go`.
- To persist another `/root` path: stop what uses it, move it into
  `root-home/`, add it to the loop, and symlink it by hand once.
- The backup keeps `root-home/` but excludes `root-home/.vscode-server/`
  (~1.1G, reinstalled on first connect).
- Claude Code writes `.claude.json` through the symlink without replacing it
  (verified across a reboot, 2026-10-18).

---

## Docker stacks

The four stacks are plain `docker compose` projects, run from their directories
in this repo, started and stopped by the User Scripts below. Compose Manager
doesn't start them, but it does stop them (see Rebooting).

- **Order:** up `network-services` → `cloud` → `homeassistant` →
  `media-services`; down in reverse. `network-services` creates the SWAG
  network the others join.
- **Fixed addresses:** every container has one, and Docker auto-assigns only
  from a separate `ip_range`. See [CLAUDE.md §4](CLAUDE.md#4-stack-conventions).
- **The array does not auto-start** after boot (Main → Array Operation).
  Start it by hand, then start the stacks.
- **Restart policies** are `always` / `unless-stopped`, so containers that were
  only stopped come back on their own, in no particular order, when the array
  starts. Containers removed with `docker compose down` do not; start them with
  **Docker Stacks Up**.

### Rebooting without Docker Stacks Down/Up

Works, and needs no follow-up (verified 2026-10-18). What Unraid does:

1. **Array stop:** Compose Manager's `event/stopping_docker` hook runs
   `compose stop` on every stack directory under its projects folder, which is
   this repo: all four at once, in no order. Its log lines read
   `Stopping compose stack: ` with a blank name, since these directories have
   no `name` file. Then `rc.docker stop` stops the Docker daemon, which sends
   SIGTERM to anything left and waits up to 30 s. The databases log a clean
   shutdown.
2. **Array start:** `rc.docker` starts the daemon, which restarts every
   container by its restart policy, all within about 2 s. `depends_on` and stack
   order are ignored.

Stack order doesn't matter here because `stop` keeps the containers and
networks; only `down` deletes `nginx_network`. Containers that start before
what they depend on retry and recover within a minute or two: Home Assistant
logs `Unknown server host 'mariadb-ha'`, nebula-sync restarts a few times
until Pi-hole listens, Pi-hole briefly logs `no such table: gravity` while
nebula-sync rebuilds it.

Run Docker Stacks Down/Up instead when the networks must be recreated (a new
`docker.img`, a changed subnet or `ip_range`); the OS update steps below also
use them. Unraid's shutdown doesn't check that the Pi's Pi-hole answers; the
scripts do.

The previous boot's syslog is kept at `/boot/logs/syslog-previous`;
`/var/log` itself is RAM and starts empty each boot.

### DNS: never both hosts down

Unraid and the Raspberry Pi are the LAN's only DNS servers, each running
Pi-hole in its `network-services` stack. Before stopping Unraid's
`network-services` (or rebooting Unraid), make sure the Pi's Pi-hole answers;
don't take the Pi down at the same time. The stack scripts check this for you.

---

## User Scripts

Plugin: **User Scripts**. Scripts are under
`/boot/config/plugins/user.scripts/scripts/`, one folder each (`script` plus
`name`, optional `description`).

| Script | Schedule | Does |
|---|---|---|
| Backup to Time Capsule | Weekly, Sun 04:30 | Stops the stacks, copies `/boot`, appdata, the Immich DB dump and the Pi's `network-services` to the Time Capsule, restarts the stacks. Log: `/var/log/unraid_backup.log` |
| Pi-hole device names | Daily, 03:30 (custom cron `30 3 * * *`) | Copies the router's client-list names into the Unraid Pi-hole's Local DNS records, so the query log shows them ([issue #2](https://github.com/pagrossi91/home-lab/issues/2), [network-services README](network-services/README.md#device-names-in-the-query-log)). Login: `router.cred`. Runs after Watchtower's 03:00 restart. Run by hand after renaming devices |
| Docker Stacks Down | Manual | Stops all four stacks in order |
| Docker Stacks Up | Manual | Starts all four stacks in order |
| Copy from Time Capsule, Copy files with Clean File Paths and Names, Clean up dirs | Manual | One-off file migration helpers, not part of the stack setup |
| delete.ds_store, delete_dangling_images, viewDockerLogSize | Disabled | Stock examples |

**How the plugin runs a script:** it copies `script` to
`/tmp/user.scripts/tmpScripts/<name>/script`, strips `\r`, adds `#!/bin/bash`
if missing, makes it executable, and runs the copy. The run's output goes to
`log.txt` beside it. That copy is why scripts on FAT can run at all, and why
editing a script doesn't affect a run already in progress.

**Schedules:** change them in the UI (Settings → User Scripts). If editing
`schedule.json` by hand, also copy it to `/tmp/user.scripts/schedule.json`;
the runtime reads that cached copy and only refreshes it when it is missing.
A **custom** cron schedule also needs its line in
`/boot/config/plugins/user.scripts/customSchedule.cron`, then
`/usr/local/sbin/update_cron` to load it into `/etc/cron.d/root`. The UI's
Apply does both.

### Shared stack functions

Stopping and starting the stacks lives in one file,
`/boot/config/homelab-stacks.sh`, that the three stack-related scripts load
and call:

```bash
. /boot/config/homelab-stacks.sh
start_stacks
```

| Function | Does |
|---|---|
| `stop_stacks [--watchdog]` | Stops the dependent stacks, then `network-services` only once the Pi's Pi-hole answers (waits `DNS_WAIT_MINUTES`, default 10; otherwise leaves it running). `--watchdog` also starts a background check that restarts `network-services` if the Pi stops answering |
| `start_stacks` | Stops the watchdog, starts `network-services`, waits 30 s, starts the rest |
| `log "msg"` | Timestamped line to stdout, and to `$LOG_FILE` if set |

Both stack functions return non-zero if any stack failed.

| Caller | Calls |
|---|---|
| Backup to Time Capsule | `stop_stacks --watchdog` … `start_stacks` |
| Docker Stacks Down | `stop_stacks`, with `DNS_WAIT_MINUTES=2` (no watchdog: it would outlive the script) |
| Docker Stacks Up | `start_stacks` |

Change stack behaviour in the shared file, not in the scripts, so all three
stay in step. The file sits outside `user.scripts/scripts/` so it isn't listed
in the UI as a runnable script. `PI_DNS_HOST` comes from
`homelab-backup.conf`.

---

## Backup to Time Capsule

The User Script of that name, weekly on Sundays at 04:30 (via
`/etc/cron.weekly`). Its real target (Time Capsule host, share, credentials)
and `PI_DNS_HOST` are in `/boot/config/homelab-backup.conf`, `chmod 600`. The
script is deliberately not in the repo: the plugin owns it, and `/boot` is
itself backed up.

**What it backs up.** The bar: everything needed to rebuild the configuration
as it was; not history, logs, caches, or anything an app re-downloads.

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

**Stacks are stopped first.** The script runs with `STOP_STACKS=1`, so
databases (Plex, `*arr` sqlite, MariaDB, InfluxDB, Nextcloud) are copied with
their stacks down. The exception is `network-services`, which is copied live if
the Pi's Pi-hole isn't answering: `stop_stacks --watchdog` (see
[Shared stack functions](#shared-stack-functions)) stops it only while the Pi
answers, and restarts it early if the Pi stops answering. With `STOP_STACKS=0`
everything is copied live.

**Transport.** The Time Capsule runs its own Samba server (since 2026-09), so
it is mounted `vers=3.1.1,seal`: password-authenticated and encrypted on the
wire. That Samba refuses SMBv1, so the old `vers=1.0,sec=none` mount fails with
`mount error(95)`. The share still holds every secret on the server; anyone
with its password or the disk itself has them all. How the Samba is installed,
and that an Apple firmware update removes it, is in [TIMECAPSULE.md](TIMECAPSULE.md).

rsync runs with `--modify-window=1`: the Time Capsule keeps whole-second
timestamps, and without it every file looks changed each week.

### Restoring

Copy files back from the share, then restore their permissions. The share
keeps neither modes nor owners, so a restored WireGuard or SWAG key would come
back world-readable. Run from `/mnt/user/appdata` (Unraid) or `/home/rpi3`
(Pi, with sudo):

```bash
zcat <backup>/permissions.txt.gz | while read -r m u g p; do
  [ -e "$p" ] && chown -h "$u:$g" "$p" && chmod "$m" "$p"; done
```

A file replaced or deleted in the last 30 days is under `_versions/<date>/`.

---

## Plugins

| Plugin | Use |
|---|---|
| User Scripts | Backup, stack and Pi-hole name scripts above |
| Community Applications | App/plugin installs |
| Compose Manager | Doesn't start the stacks; its array-stop hook `compose stop`s them (projects folder = this repo) |
| Appdata Backup | Installed; not configured (the User Scripts backup replaces it) |
| NUT | UPS monitoring |

---

## Updating Unraid OS

Point releases (e.g. 7.3.2 → 7.3.3): read the release notes at
[docs.unraid.net](https://docs.unraid.net/unraid-os/release-notes/) for
breaking changes first.

1. Check the Pi's Pi-hole answers: `dig @<pi> example.com`.
2. **Plugins → Check for Updates**; update plugins first.
3. **User Scripts → Docker Stacks Down** (foreground).
4. **Tools → Update OS**; install the new version. Don't reboot from there yet.
5. **Main → Stop** the array (optional; surfaces a stuck unmount before the
   reboot).
6. Reboot.
7. Confirm the version, then **Main → Start** the array.
8. **User Scripts → Docker Stacks Up**.
9. `docker ps`: every container up. Check DNS, Home Assistant and SWAG.

Docker Stacks Up deploys whatever is in the working tree, uncommitted edits
included. The previous OS version is kept for rollback (Tools → Update OS).
The next Sunday backup confirms the Time Capsule mount still works on the new
kernel.
