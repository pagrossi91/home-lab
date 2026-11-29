# Service inventory: what every service needs to run

For the "Inventory what every service needs to run" ticket (#29) on the map
"Decide how changes are developed, tested and deployed, given the checkout is
production" (#19). **Facts only, no decisions.** Taken 2026-11-29 from `main`
at `931df0e` on Unraid and from the Pi's live checkout. Secrets are described
by key and file name only, never by value. Real LAN/WAN addresses are not
reproduced here.

Classes (from `GLOSSARY.md` on branch `19-glossary`):

| Tag | Class |
|---|---|
| **H** | hand-authored config |
| **A** | app-editable config |
| **D** | service data |
| **S** | secret (credential, key, token, or real LAN/WAN address) |

A mount tagged `D+S` is a service data directory that also holds secrets, for
example an `*arr` `config.xml` with its `<ApiKey>`.

---

## 1. Cross-cutting findings

1. **All service data lives inside the repo tree, on both hosts.** Every
   stack's live `.env` sets `APPDATA_DIR=.`, and `cloud` uses `./` paths
   directly. Each `${APPDATA_DIR}/<svc>` mount is therefore
   `<stack>/<svc>/` inside the checkout. The only host paths outside the
   tree are:
   - `ARRAY_DIR` (`/mnt/user/vault`): bulk data (media, Immich library and
     Postgres, Nextcloud files, Frigate recordings)
   - `/var/run/docker.sock` (Watchtower, Portainer)
   - `../../.docker/config.json` (Watchtower), which resolves to the
     checkout's parent: `/mnt/user/appdata/.docker/config.json` on Unraid,
     `/home/rpi3/.docker/config.json` on the Pi
   - `/etc/localtime` (Immich), `/dev/*` devices (Frigate)
2. **UNRAID.md's Layout table is wrong on this point.** It lists
   `/mnt/user/appdata/<service>` as "Service data, outside the repo". No such
   directories exist: `/mnt/user/appdata` holds only `homelab/`, the
   worktrees, `.docker/`, `root-home/`, an `.env` backup directory, a branch
   archive and the rotation checklist. The stack READMEs and `.env.example`
   comments still suggest `APPDATA_DIR=/mnt/user/appdata/<stack>` "for
   Unraid", which is not what runs.
3. **Size inside the tree: about 34 GB on Unraid**, dominated by Plex (13 G),
   Lidarr (6.5 G), Immich ML model cache (2.7 G), Pi-hole (2.2 G), Nextcloud's
   MariaDB (1.9 G), InfluxDB (1.8 G), slskd (1.4 G, disabled service) and HA's
   MariaDB (1.3 G). The Pi's tree holds about 1.4 GB (Pi-hole 1.3 G).
4. **Tracked files that a container reads directly from the checkout:**

   | Tracked file | Used by | How |
   |---|---|---|
   | `homeassistant/config/*.yaml`, `blueprints/`, `themes/` | Home Assistant | Inside the `config/` directory mount, beside untracked state |
   | `homeassistant/frigate/config/config.yml` | Frigate | Single-file bind mount. Frigate's other `/config` files therefore live in the **container's writable layer**: `frigate.db`, `.jwt_secret`, `backup.db`, `model_cache/` (dated today inside the container). Any recreate, including a Watchtower update, discards them. The copies in the host dir date from 2025-07-17, from an earlier whole-directory mount |
   | `network-services/dnscrypt/proxy/config/dnscrypt-proxy.toml` | dnscrypt-proxy | The only file in a directory mount |
   | `network-services/pi-hole/etc-pihole/adlists.list` | Pi-hole | Inside the `etc-pihole/` data mount |
   | `cloud/immich/hwaccel.ml.yml` | Compose (`extends`) | Read at `compose up`, not mounted |
   | `network-services/dhcp-helper/Dockerfile` | — | Its service is commented out |

5. **Untracked hand-authored config that a rebuild needs.** It exists only in
   the live tree and the Time Capsule backup:

   | File(s) | Why untracked | Holds |
   |---|---|---|
   | `network-services/swag/config/nginx/proxy-confs/*.subdomain.conf` (11 custom files) | Under SWAG's data dir; each has 1–2 real LAN IPs | Upstream app address and port, LAN-only `444` rule |
   | `swag/config/nginx/ssl.conf`, `site-confs/security-headers.conf` | Under SWAG's data dir | HSTS and fallback headers (network-services README → Security Headers) |
   | `swag/config/fail2ban/jail.local` | Under SWAG's data dir | Jails, `recidive`, `ignoreip` |
   | `swag/config/dns-conf/duckdns.ini` | Secret (DuckDNS token) | Certificate DNS validation |
   | `homeassistant/mosquitto/config/mosquitto.conf` | Under the mosquitto dir; no address or secret in it | Listener, persistence, auth settings |
   | `homeassistant/mosquitto/config/mqttuser` | Secret (password hashes) | MQTT users |
   | `media-services/recyclarr/recyclarr.yml` (+ `settings.yml`) | Secret (Sonarr/Radarr API keys); on the CLAUDE.md never-allow-list | TRaSH profile sync |
   | `homeassistant/config/secrets.yaml` | Secret | 15 keys, see §3.3 |
   | `cloud/nextcloud/config/www/nextcloud/config/config.php` | Secret + app-editable (Nextcloud writes it); 1 real LAN IP | `trusted_proxies`, `trusted_domains`, DB credentials, instance secret |

   The SWAG files are also copied by hand to the Pi for failover
   (network-services README → Failing Over SWAG to the Pi).

6. **Secret-bearing files beyond `.env`:** `homeassistant/config/secrets.yaml`;
   `homeassistant/config/*.pem` (3, Lutron Caséta client cert and key);
   `homeassistant/config/tesla_fleet.key`; `homeassistant/config/.storage/`
   (integration tokens, `http` trusted proxies); `homeassistant/frigate/config/.jwt_secret`;
   `mosquitto/config/mqttuser`; `recyclarr/recyclarr.yml`; every `*arr`
   `config.xml`; `sabnzbd/sabnzbd.ini`; `seerr/settings.json`;
   `nextcloud/.../config.php`; `swag/config/dns-conf/duckdns.ini`, `swag/config/keys/`,
   `swag/config/etc/letsencrypt/`; `wireguard/config/` (server and peer keys);
   `pi-hole/etc-pihole/tls*.{crt,pem}`, `cli_pw`, `pihole.toml` (56 real LAN
   IPs: local DNS records); `network-services/pi-hole/piholeconfig.env`;
   `homeassistant/secure-remote-access/.env`.
7. **`.env` ↔ `.env.example` parity holds.** All five pairs on Unraid
   (`cloud`, `homeassistant`, `homeassistant/secure-remote-access`,
   `media-services`, `network-services`) and the Pi's `network-services` have
   identical key sets.
8. **No current drift.** `git status` was clean on Unraid and on the Pi at the
   time of the inventory, so HA's UI-managed files matched `main`.
9. **No named Docker volumes in any compose file.** Everything is a bind
   mount, except Frigate's tmpfs `/tmp/cache` and an anonymous volume Redis's
   image declares at `/data` (Immich's cache). Docker holds 40 volumes,
   almost all anonymous leftovers.
10. **Orphaned or disabled service directories** (in the tree, no running
    service uses them):

    | Dir | Size | State |
    |---|---|---|
    | `homeassistant/grafana/` | 38 M | Service commented out |
    | `homeassistant/node-red/` | 84 K | Service commented out |
    | `homeassistant/zwave-config/` | 8 K | Service commented out |
    | `homeassistant/secure-remote-access/` | 96 K | **Untracked compose stack** (nginx + certbot, own `.env`), not running; superseded by SWAG |
    | `homeassistant/config/dahua-pre-serial-backup-*` (2) | — | Not referenced by config; names suggest backups made by the `dahua` custom component |
| `homeassistant/frigate/config/` (all but `config.yml`) | 47 M | Stale since 2025-07-17; see §1.4 |
    | `media-services/gluetun/`, `qbittorrent/`, `slskd/` | 8.5 M, 103 M, 1.4 G | Services commented out (no VPN subscription) |
    | `network-services/dnscrypt/server/` | — | Service commented out |
    | `network-services/pi-hole/piholeconfig.env` | — | Not referenced by any compose file; absent on the Pi |

11. **The Pi's checkout** (`~/homelab`, host `aarch64`): on `main` at
    `5b32438` (2026-10-18), 14 commits behind `origin/main`, clean tree. Its
    `origin/main` ref has not been fetched since. None of the 14 commits
    touches `network-services/`, so the running config matches `main`. It
    runs `pihole`, `dnscrypt-proxy`, `wireguard`, `portainer` and `watchtower`
    (profile `pi`, `HOST_TAG=rpi3`). Only `network-services/.env` exists, plus a
    `network-services/.env.bak-2026-10-18`. The other three stack directories
    hold tracked files only. `swag/config/` (69 M) is the hand-synced copy of
    Unraid's.

---

## 2. Mounts per service

"In tree" means the host path is inside the checkout. "Tracked" is per
`git ls-files`. Every in-tree path not marked tracked is ignored by the
deny-by-default `.gitignore`.

### 2.1 `network-services` (both hosts; profile shown where limited)

| Service | Host path → container | Class | In tree | Tracked |
|---|---|---|---|---|
| duckdns `[unraid]` | `duckdns/config` → `/config` | D | yes | no |
| wireguard | `wireguard/config` → `/config` | D+S (keys, peer confs) | yes | no |
| | `wireguard/lib/modules` → `/lib/modules` | D | yes | no |
| pihole | `pi-hole/etc-pihole/` → `/etc/pihole/` | D+S+A (`pihole.toml` is UI-written; `adlists.list` tracked) | yes | `adlists.list` only |
| | `pi-hole/etc-dnsmasq.d/` → `/etc/dnsmasq.d/` | D (empty) | yes | no |
| | `pi-hole/var-log/` → `/var/log/pihole/` | D (logs) | yes | no |
| nebula-sync `[unraid]` | — (env only: both Pi-hole URLs and passwords) | — | — | — |
| dnscrypt-proxy | `dnscrypt/proxy/config` → `/config` | H | yes | yes |
| watchtower | `/var/run/docker.sock` | host | no | — |
| | `../../.docker/config.json` → `/config.json` | H (empty file, must exist) | no | no |
| portainer | `/var/run/docker.sock` | host | no | — |
| | `portainer/data` → `/data` | D+S (admin account) | yes | no |
| swag `[unraid, failover]` | `swag/config` → `/config` | D+S+H (see §1.5) | yes | no |

Env-only secrets: `DUCKDNS_TOKEN`, `PIHOLE_WEBPASSWORD`, `PIHOLE_1_PWD`,
`PIHOLE_2_PWD`, `WATCHTOWER_NOTIFICATION_EMAIL_SERVER_PASSWORD`; addresses
`SERVER_IP`, `PIHOLE_UNRAID`, `PIHOLE_RPI3`, `PIHOLE_*_URL`, `DOMAIN`.
Per-host values: `COMPOSE_PROFILES`, `HOST_TAG`, `WG_SERVERPORT`,
`WATCHTOWER_SCHEDULE`.

### 2.2 `cloud` (Unraid; project name `cloud-services`)

| Service | Host path → container | Class | In tree | Tracked |
|---|---|---|---|---|
| immich-server | `${UPLOAD_LOCATION}` (array) → `/data` | D (photo library) | no | — |
| | `/etc/localtime` | host | no | — |
| | `env_file: .env` (whole file passed in) | S | yes | no |
| immich-machine-learning | `immich/ml/model-cache` → `/cache` | D (re-downloadable) | yes | no |
| | `immich/hwaccel.ml.yml` (`extends`) | H | yes | yes |
| redis | anonymous volume `/data` | D (cache) | no | — |
| database (Postgres) | `${DB_DATA_LOCATION}` (array) → PG data | D | no | — |
| nextcloud | `nextcloud/config` → `/config` | D+S+A (`config.php`) | yes | no |
| | `${ARRAY_DIR}/cloud_data/nextcloud` → `/data` | D (user files) | no | — |
| mariadb-nc | `mariadb-nc` → `/var/lib/mysql` | D | yes | no |

Env-only secrets: `DB_PASSWORD`, `MYSQL_ROOT_PASSWORD`, `MYSQL_NC_PASSWORD`.
`nginx_network` is declared `external` but no service joins it.

### 2.3 `homeassistant` (Unraid)

| Service | Host path → container | Class | In tree | Tracked |
|---|---|---|---|---|
| homeassistant | `config` → `/config` | mixed, see below | yes | partly |
| mariadb-ha | `mariadb-ha` → `/var/lib/mysql` | D (history; excluded from backup) | yes | no |
| influxdb | `influxdb2/data` → `/var/lib/influxdb2` | D+S (users, tokens) | yes | no |
| | `influxdb2/config`, `influxdb2/scripts` | — (both empty) | yes | no |
| mosquitto | `mosquitto/config` → `/mosquitto/config` | H (`mosquitto.conf`) + S (`mqttuser`) | yes | no |
| | `mosquitto/data`, `mosquitto/log` | D | yes | no |
| frigate | `frigate/config/config.yml` → `/config/config.yml` | H (Frigate's UI editor can also write it, so A) | yes | yes |
| | *(not mounted)* `/config/frigate.db`, `.jwt_secret`, `model_cache/` | D+S, in the container layer, lost on recreate (§1.4) | no | — |
| | `${ARRAY_DIR}/home_nvr/frigate/storage` → `/media/frigate` | D (recordings) | no | — |
| | tmpfs `/tmp/cache`; `/dev/bus/usb`, `/dev/dri/renderD128` | host | no | — |
| matterjs-server | `matter/data` → `/data` | D+S (fabric credentials) | yes | no |

Inside `homeassistant/config/`:

| Path | Class | Tracked |
|---|---|---|
| `configuration.yaml`, `groups.yaml`, `manual_automations.yaml`, `ui-lovelace.yaml` | H | yes |
| `automations.yaml`, `scripts.yaml`, `scenes.yaml` | A (UI editor writes them) | yes |
| `blueprints/`, `themes/` | H (blueprints can be imported from the UI, so also A) | yes |
| `secrets.yaml` | S | no |
| `.storage/` | D+S+A (integrations, auth, entity registry, `http` trusted proxies) | no |
| `custom_components/` (12, incl. `hacs`), `www/community/` (6 cards) | D (reinstalled by HACS) | no |
| `www/custom-lovelace/upcoming-media-card/` | D (manually installed card, not HACS) | no |
| `*.pem` (3), `tesla_fleet.key` | S | no |
| `nest/`, `.cloud/`, `tts/`, `media/`, `backups/`, `deps/`, `.cache/`, logs, `.HA_VERSION` | D | no |

Env-only secrets: `MYSQL_ROOT_PASSWORD`, `MYSQL_HA_PASSWORD`,
`INFLUXDB2_PWD`, `INFLUXDB2_ADMINTOKEN`, `mosquitto_pwd`, `amcrest_pwd`;
addresses `SERVER_IP`, `amcrest_ip_*`.

### 2.4 `media-services` (Unraid)

Every `${APPDATA_DIR}/<svc>` below is in tree and untracked.

| Service | Host path → container | Class |
|---|---|---|
| plex | `plex/database` → `/config` | D+S (Plex token, `Preferences.xml`; watch history in `Plug-in Support/`) |
| | `plex/transcode/temp` → `/transcode` | D (scratch) |
| | `${ARRAY_DIR}/servarr_data/media/` → `/data/media/` | D (library) |
| | Nextcloud home-videos folder on the array → `/data/homevideos` | D |
| prowlarr | `prowlarr` → `/config` | D+S (`config.xml` ApiKey, indexer creds) |
| radarr, radarr4k, sonarr, sonarr4k | `<svc>` → `/config` | D+S (`config.xml` ApiKey; download-client creds in DB) |
| | `${ARRAY_DIR}/servarr_data/` → `/data` | D |
| lidarr-paul, lidarr-lisa | `lidarr/paul`, `lidarr/lisa` → `/config` | D+S |
| | `${ARRAY_DIR}/servarr_data/` → `/data` | D |
| seerr | `seerr` → `/app/config` | D+S (`settings.json`) |
| bazarr | `bazarr` → `/config` | D+S (provider creds, *arr API keys) |
| | `${ARRAY_DIR}/servarr_data/media` → `/data/media` | D |
| sabnzbd | `sabnzbd` → `/config` | D+S (`sabnzbd.ini`: Usenet server creds, API key) |
| | `${ARRAY_DIR}/servarr_data/usenet` → `/data/usenet/` | D |
| recyclarr | `recyclarr` → `/config` | H+S (`recyclarr.yml`) + D (`state/`, `resources/`, logs) |
| navidrome | `navidrome` → `/data`; `navidrome/temp` → `/music` (deliberately empty) | D+S (user accounts) |
| | 5 × `${ARRAY_DIR}/servarr_data/media/music/...` | D |

Env-only secrets: `PLEX_CLAIM` (one-time, first start only),
`ND_LASTFM_APIKEY`, `ND_LASTFM_SECRET`, `ND_SPOTIFY_ID`, `ND_SPOTIFY_SECRET`;
addresses `ADVERTISED_IPS`, `LAN_SUBNET`, `SERVER_IP`. Keys for the disabled
services (`Nord_*`, `Proton_*`, `HTTPPROXY_*`, `SLSKD_*`, `NZBGET_*`) are
still in `.env`.

---

## 3. Manual steps before and after `docker compose up` on a clean clone

Gathered from the stack READMEs, UNRAID.md and the compose files. **Before
up** means the stack fails or misbehaves without it. **After up** means state
an app keeps in its service data: a clean clone gets it only by redoing the
step by hand or by restoring from the backup.

### 3.1 Host and network (outside any stack)

- Docker and Compose installed (Pi: plus `dnsutils`, `tcpdump` for the
  README's checks).
- Unraid: array started by hand (no auto-start); `/boot/config/go`,
  `homelab-stacks.sh`, the User Scripts, `homelab-backup.conf`, `*.cred`
  (UNRAID.md). Docker's appdata path set to the repo. Compose Manager's
  projects folder pointed at the repo.
- Router: forward 443/tcp to Unraid and each host's WireGuard UDP port; DHCP
  DNS 1/2 = the two Pi-holes; don't advertise the router as DNS; WAN DNS = the
  two Pi-holes; automatic IPv6 DNS disabled.
- A DuckDNS account and subdomain.
- Unraid root's SSH key authorized on the Pi (SWAG sync, backup pull).

### 3.2 `network-services`

Before up:
1. `cp .env.example .env` and fill in. Set the per-host values
   (`COMPOSE_PROFILES`, `HOST_TAG`, `WG_SERVERPORT`, `WATCHTOWER_SCHEDULE`).
2. `mkdir -p` the mount directories and `chown -R 1000:1000` them (README →
   Directory Structure Setup).
3. `touch ../../.docker/config.json`. A missing bind source makes Docker
   create a directory in its place (README: "run `touch` first unless you
   like errors").
4. The tracked `dnscrypt-proxy.toml` is already in place.
5. Order: `duckdns` up first and given time to update, so SWAG's DNS
   challenge succeeds.

After up:
- SWAG: generates certs; then the 11 custom proxy-confs, `ssl.conf` edits,
  `security-headers.conf` and `jail.local` (none are in git). Then `rsync`
  the config to the Pi.
- Pi-hole: check the upstream and listening mode (they come from env);
  extra blocklists are added in the UI. Nebula-sync then pushes them to the Pi.
- Portainer: create the admin user on first visit.

### 3.3 `homeassistant`

Before up:
1. `cp .env.example .env` and fill in.
2. `nginx_network` must exist (from `network-services`).
3. Create `config/secrets.yaml` by hand, with keys `server_IP`, `rpi3_IP`,
   `duckdns_domain`, `duckdns_token`, `amcrest_ip`, `amcrest_uname`,
   `amcrest_pwd`, `spotify_client_id`, `spotify_client_secret`, `db_url`,
   `influx_token`, `qbit_url`, `qbit_uname`, `qbit_pwd`, `ha_external_url`.
   There is no `secrets.yaml.example`, and `db_url` duplicates `.env` values
   (the `.env.example` comment says so).
4. Create `mosquitto/config/mosquitto.conf` (content only in the README) and
   `mqttuser`, then `mosquitto_passwd -c ... ha_user` and `chmod 0700`.
5. Frigate: `config.yml` is tracked; recordings dir on the array.
6. InfluxDB: `DOCKER_INFLUXDB_INIT_MODE: setup` is commented out, so an
   empty data dir isn't set up automatically. The `INIT_*` env values are
   used only in setup mode.

After up (all in `.storage/` or `custom_components/`):
- Onboarding (owner account); install HACS, then the custom components and
  cards; install the Frigate integration.
- Add integrations in the UI: MQTT (`mosquitto-mqtt:1883`, `ha_user`),
  Frigate, Matter (`ws://172.21.0.1:5580/ws`), and the rest (Lutron, Tesla,
  Nest, Pi-hole, ...). Their certs and keys sit as loose files in `config/`.
- Trusted proxies for SWAG (Unraid gateway path and the Pi's LAN IP) in
  `.storage/http`.
- Matter: devices re-commissioned unless `matter/data` is restored.

### 3.4 `cloud`

Before up:
1. `cp .env.example .env` and fill in. `UPLOAD_LOCATION` and
   `DB_DATA_LOCATION` point at the array.
2. The `nginx_network` external declaration (see §2.2).

After up:
- Immich: admin account, libraries. The DB restore uses the nightly dump the
  backup copies (`immich-db/`), because Postgres is outside appdata.
- Nextcloud: setup wizard against `mariadb-nc`. Then in `config.php`:
  `trusted_proxies` (`172.20.0.1` and the Pi's LAN IP) and `trusted_domains`.

### 3.5 `media-services`

Before up:
1. `cp .env.example .env` and fill in.
2. `nginx_network` must exist.
3. Create the `servarr_data/{usenet,media,...}` tree on the array, and the
   appdata dirs with `chown 1000:1000`. The README's `mkdir` list is
   out of date: it names `overseerr` and a single `lidarr`, and has no
   `seerr`, `lidarr/{paul,lisa}`, `navidrome`, `radarr4k` or `sonarr4k`.
4. `PLEX_CLAIM` must be fresh (valid for minutes) on a first start.
5. Recyclarr: `RECYCLARR_CREATE_CONFIG=false`, so `recyclarr.yml` must
   already exist, written by hand with the Sonarr/Radarr API keys. Those
   keys exist only after the `*arr`s have started once.

After up (all inside each app's data dir):
- SABnzbd wizard: Usenet server credentials, folders, categories.
- Prowlarr: indexers; apps (each `*arr` with its API key).
- Each Radarr/Sonarr/Lidarr: media management, download client (SABnzbd),
  root folders, quality profiles (partly from Recyclarr).
- Bazarr: Sonarr/Radarr API keys, subtitle providers.
- Seerr: Plex sign-in, libraries, Radarr/Sonarr services; local sign-in
  disabled.
- Plex: server setup, libraries.
- Navidrome: user accounts and libraries.

### 3.6 The Pi

As in §3.2, with the `pi` profile. Plus: copy Unraid's `swag/config/` over
for failover. Nebula-sync on Unraid then fills its Pi-hole.

---

## 4. Notes for the open tickets

Pointers to where each fact above bears. No decisions here.

- **Where service data lives:** §1.1–1.3, §1.10 (what would move, sizes,
  orphans); §1.4 (Frigate's DB is in no mount at all; tracked files that are mounted from inside data
  directories, so they'd need their own mount if data moved: Frigate
  `config.yml`, `dnscrypt-proxy.toml`, `adlists.list`, HA `config/`).
- **How secrets are sourced:** §1.6, §3.3 step 3 (no template for
  `secrets.yaml`), §1.5 (secret-bearing *config* files that aren't key=value:
  `recyclarr.yml`, `config.php`, `mqttuser`, `duckdns.ini`); Pi is
  `aarch64`.
- **Drift back into git:** §2.3 (HA's UI-written files; Frigate's
  `config.yml`; Pi-hole's `pihole.toml` is app-editable but untracked);
  §1.8.
- **Bootstrap runbook (fog):** §3 is the current list; §1.5 is what a clean
  clone can't reproduce from git at all.
