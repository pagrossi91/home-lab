# Time Capsule — Samba setup

The weekly backup (see [UNRAID.md → Backup to Time Capsule](UNRAID.md#backup-to-time-capsule))
writes to an Apple AirPort Time Capsule. Stock Apple firmware only speaks
**SMBv1 and AFP**, and its SMBv1 file sharing allows anonymous logins. The
backup instead mounts it **SMB 3.1.1 with encryption** (`vers=3.1.1,seal`),
which only works because the Time Capsule runs its own Samba server installed
by [TimeCapsuleSMB](https://jamesyc.github.io/TimeCapsuleSMB/)
([source](https://github.com/jamesyc/TimeCapsuleSMB)).

Real values (host, share name, credentials file) live in
`/boot/config/homelab-backup.conf`, never here.

## What TimeCapsuleSMB installs

- A static Samba 4.x build, run from RAM.
- Loader scripts in `/mnt/Flash` on the Time Capsule. Apple wipes everything
  else on the device's filesystem at reboot.
- A `.samba4` folder at the root of the Time Capsule's disk.
- Defaults: SMB2–SMB3 only, guest access off, password = the Time Capsule's
  device password (any username). With encryption required it negotiates
  AES-128-CCM.

This device is on firmware 7.8.x, which as far as I know only the 802.11ac
(Gen 5) Time Capsule runs. On Gen 5, Samba starts by itself after every
reboot. Gen 1–4 need a boot-hook flash patch or a manual `activate` after each
reboot. See the project README before touching that; its `flash` command is
the one step that can brick the device.

## ⚠️ An Apple firmware update removes it

The project docs don't say what an Apple firmware update does. In practice,
the update from 7.6.x to 7.8.1 on 2026-11-29 **removed the Samba install**.
The device went back to Apple's SMBv1 file sharing, and:

- the backup's mount failed with `SMB response too short` / `mount error(112): Host is down`;
- `smbclient -m SMB3` failed negotiation (`NT_STATUS_INVALID_NETWORK_RESPONSE`);
- an SMBv1 anonymous login succeeded.

The backup script mounts before stopping any stacks, so a failed mount costs
no downtime. It does mean no backup gets written until Samba is reinstalled.

**After every Time Capsule firmware update:** reinstall Samba, then check that
it mounts.

## Reinstall

Takes 10–20 minutes, and the Time Capsule reboots at the end. Existing
backups on the disk are not touched.

**macOS app** (macOS 14+, what was used on 2026-11-29). Download
`TimeCapsuleSMB.dmg` from the project's releases page. Add the device, enter
the device password, and let the app enable SSH. Then **Install / Update →
Install / Update Samba**, and run a Checkup afterwards.

**CLI** (macOS 12+ or Linux; Python 3.9+, OpenSSH 8.4+, `smbclient` for `doctor`):

```bash
git clone https://github.com/jamesyc/TimeCapsuleSMB.git && cd TimeCapsuleSMB
./tcapsule bootstrap
.venv/bin/tcapsule configure
.venv/bin/tcapsule deploy      # safe to re-run over an existing install
.venv/bin/tcapsule doctor
```

Re-running `deploy` is also how to update an existing install, and it finishes
an interrupted one. There is no rollback. `tcapsule uninstall` removes the
whole thing.

## Verify from Unraid

```bash
. /boot/config/homelab-backup.conf
M=$(mktemp -d)
mount -t cifs "//${TC_HOST}/${TC_SHARE_NAME}" "$M" \
  -o "credentials=${TC_CREDENTIALS},vers=3.1.1,seal,nosharesock" \
  && grep -E 'Dialect|cipher' /proc/fs/cifs/DebugData | head -2 \
  && ls "$M/unraid-backups"
# quick speed check: 40 MB write (no bc on Unraid; dd prints the rate)
dd if=/dev/urandom of="$M/unraid-backups/.speedtest" bs=1M count=40 conv=fdatasync
rm -f "$M/unraid-backups/.speedtest"; umount "$M"; rmdir "$M"
```

Expect dialect `0x311` and an AES cipher. For speed, about 5 MB/s write and
read is normal. Encryption costs roughly two thirds of the Time Capsule's raw
throughput, and the project's own benchmark is about 5.7 MB/s encrypted on
Gen 5.

## If backups slow down

Between 2026-11-15 and 2026-11-29 the Time Capsule degraded to about
0.36 MB/s in both directions. The appdata step grew from 1h40m to 8h37m, with
every stack down for the whole run (`STOP_STACKS=1`). The network was not the
cause: there was no loss on rapid full-size pings, the MTU was clean, and
Unraid's NIC showed no errors. The SMB connection, though, was receive-window
limited up to 99% of the time and showed retransmit timeouts.

A reboot plus the Samba reinstall brought it back to about 5 MB/s. Both
changed at once, so it isn't known which one fixed it. **If it happens again,
reboot the Time Capsule first** and re-run the speed check above.
