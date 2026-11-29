# Validation options on a single Unraid host

Research for #32 (map: #19). Gathered 2026-11-29. **Findings only, no
decision.** Choosing an approach is a later grilling ticket (#36).

Sources: Docker / Compose docs and the Compose Specification, plus first-party
docs or source for Frigate, Home Assistant, MQTT, Watchtower, Immich and
dnscrypt-proxy. The local inventory comes from the tracked compose files on
`main` (`931df0e`) and read-only `docker ps` / `docker inspect` /
`docker network inspect` / `lsusb` on the Unraid host. Real LAN addresses are
left out on purpose (CLAUDE.md §1). Claims marked *(inference)* are my
reasoning, not something a source states.

---

## Part A: What Compose and Docker give you

### A1. Separate project (`-p` / `COMPOSE_PROJECT_NAME` / `name:`)

- Compose decides the project name in this order: `-p` flag, then
  `COMPOSE_PROJECT_NAME`, then the top-level `name:`, then the directory's base
  name. "Compose uses a project name to isolate environments from each other."
  The docs list "multiple copies of a single environment… for each feature
  branch" as a use case.
  ([docs: project name](https://docs.docker.com/compose/how-tos/project-name/))
- The spec's purpose for this: "the same `compose.yaml` file can be deployed
  twice on the same infrastructure, without changes, by just passing a distinct
  name." ([compose-spec 02-model.md](https://github.com/compose-spec/compose-spec/blob/main/02-model.md))
- **The project name does not scope everything.** Things it leaves alone:
  - **Networks with `name:`.** "The name is used as is and is not scoped with
    the project name." `external: true` networks are never created; Compose
    "returns an error if one doesn't exist."
    ([docs: networks](https://docs.docker.com/reference/compose-file/networks/))
  - **`container_name`.** It is a literal name. The Engine refuses a duplicate:
    `Conflict. The container name %q is already in use by container %q`
    ([moby daemon/errors.go](https://github.com/moby/moby/blob/master/daemon/errors.go)).
  - **Host ports.** A short-syntax `ports` entry with no host IP "binds to all
    network interfaces (`0.0.0.0`)" ([compose-spec spec.md, ports](https://github.com/compose-spec/compose-spec/blob/main/spec.md)),
    so the same host port can't be published twice. You can bind to a single
    address instead, e.g. loopback, where "only the Docker host can access the
    published container port."
    ([docs: port publishing](https://docs.docker.com/engine/network/port-publishing/))
  - **`ipv4_address`.** A fixed address is only valid on a network whose
    `ipam` subnet covers it
    ([compose-spec container_spec.md](https://github.com/compose-spec/compose-spec/blob/main/container_spec.md#ipv4_address-ipv6_address)).
    A copy on its own network therefore needs its own subnet and addresses.
  - **`network_mode: host`.** The container "shares the host's networking
    namespace," and `-p`/`--publish` are "ignored."
    ([docs: host driver](https://docs.docker.com/engine/network/drivers/host/))
  - **Bind-mounted host paths and devices.** These are plain host resources,
    and a second project mounting them shares them with production.

Every stack here sets `container_name` on every service, and three of the four
pin network names (§B1). So `-p` on its own changes almost nothing for this
repo: it needs an override file as well.

### A2. Override files

- By default Compose reads `compose.yaml` plus an optional
  `compose.override.yaml`; with several `-f` files it merges them "in the order
  they're specified." `ports`, `expose`, `dns` and `tmpfs` are **concatenated**.
  `environment` and `labels` merge by key. `volumes` and `devices` merge by
  container path.
  ([docs: merge](https://docs.docker.com/compose/how-tos/multiple-compose-files/merge/))
- Because `ports` concatenate, an override can't take a host port away by
  default. The spec has two tags for this. `!reset` removes a value set by an
  earlier file (`ports: !reset []`), and `!override` "allows you to fully
  replace an attribute, bypassing the standard merge rules."
  ([docs: compose-file merge](https://docs.docker.com/reference/compose-file/merge/))
  The installed Compose is v2.40.3.
- Docker's production guide recommends "an additional Compose file, for example
  `compose.production.yaml`" that "only needs to include the changes."
  ([docs: production](https://docs.docker.com/compose/how-tos/production/))
- `profiles`: a service with no profile "is always started"; one with a
  profile "is only started if the profile is activated."
  ([docs: services](https://docs.docker.com/reference/compose-file/services/))
  `network-services` already uses `unraid` / `pi` / `failover` this way, so the
  same mechanism could keep side-effecting services out of a staging copy.
- To write one compose file per environment, interpolation needs to cover
  `container_name`, network `name:`, subnets and ports. The repo already does
  this for `network-services` and `media-services` addresses (`*_STATIC_IP`),
  but not for `homeassistant` or `cloud`, where they are literals.

### A3. Canary and rollback with plain Compose

- Redeploy one service only: `docker compose up --no-deps -d <svc>`. "The
  `--no-deps` flag prevents Compose from also recreating any services that
  `web` depends on." ([docs: production](https://docs.docker.com/compose/how-tos/production/))
- `up --wait` will "Wait for services to be running|healthy", bounded by
  `--wait-timeout` ([docs: compose up](https://docs.docker.com/reference/cli/docker/compose/up/)).
  That is a health gate a script can check, but only for services that define
  a `healthcheck`. Here that is pihole, dnscrypt-proxy, swag, frigate,
  matterjs-server, plex, immich, nebula-sync and watchtower (some from their
  images). Home Assistant, mosquitto, the databases and the *arr apps have
  none.
- **Compose has no rollback.** `update_config.failure_action: rollback` and
  `rollback_config` are part of the Compose Deploy Specification
  ([docs: deploy](https://docs.docker.com/reference/compose-file/deploy/)),
  but `docker service rollback` "must be executed on a swarm manager node"
  ([docs: service rollback](https://docs.docker.com/reference/cli/docker/service/rollback/)).
  On plain Compose, rollback means re-running `up` with the previous config and
  image. *(inference)* That needs the previous image still on disk, or pinned
  by tag/digest.
- **Data migrations are one-way.** Immich: "Downgrading to an earlier version,
  even within the same minor version, is not supported," and it "will make some
  changes to the DB during startup."
  ([Immich upgrading](https://docs.immich.app/install/upgrading/))
  Both MariaDBs set `MARIADB_AUTO_UPGRADE: true`. *(inference)* Rolling back a
  stateful service therefore means restoring its data from before the upgrade,
  not just its image.
- **Watchtower already canaries, unvalidated, every night.** It updates every
  container without `com.centurylinklabs.watchtower.enable=false`, which only
  pihole sets. It runs with `WATCHTOWER_CLEANUP=true`, which "Removes old images
  after updating", so the image to roll back to is gone. The upstream repo
  `containrrr/watchtower` is **archived** (GitHub API, `archived: true`, last
  push 2025-12-17).
  ([watchtower arguments.md](https://github.com/containrrr/watchtower/blob/main/docs/arguments.md),
  [container-selection.md](https://github.com/containrrr/watchtower/blob/main/docs/container-selection.md))

### A4. Checks that need no running stack

| Check | What it validates | Source |
|---|---|---|
| `docker compose config -q` | Parse, interpolate, merge; "Only validate the configuration" | [docs](https://docs.docker.com/reference/cli/docker/compose/config/) |
| `docker compose --dry-run up` | "test a command without changing your application stack state" | [docs](https://docs.docker.com/reference/cli/docker/compose/) |
| `hass --script check_config` | Home Assistant YAML | [HA docs](https://www.home-assistant.io/docs/tools/check_config/) |
| `python -m frigate --validate-config` | Frigate `config.yml` (`--validate-config` flag, exits after load) | [frigate/\_\_main\_\_.py v0.18.3](https://github.com/blakeblackshear/frigate/blob/v0.18.3/frigate/__main__.py) |
| `dnscrypt-proxy -check` | "check the configuration file and exit" | [dnscrypt-proxy main.go](https://github.com/DNSCrypt/dnscrypt-proxy/blob/master/dnscrypt-proxy/main.go) |

*(inference)* Each of these can run in a throwaway container, under a unique
`-p`, with the config mounted read-only and `.env.example` as `--env-file`, and
none touches a live resource. Which ones become CI is #26's call.

### A5. Full duplicate environment

Nothing in Compose forbids it: a distinct project name, plus overrides for
everything in A1's list. What limits it on this host is §B, plus capacity: the
Unraid host has **4 CPUs and 15 GiB RAM, ~10 GiB in use** (`nproc`, `free`).
Frigate alone is capped at 2 CPUs / 4 GiB, Immich ML at 1.5 / 3 GiB, and Plex at
2 / 2 GiB. *(inference)* A second full copy doesn't fit; a copy of one stack,
or of a few services, does.

---

## Part B: What stops a second copy running beside production

Inventory taken from the tracked compose files and `docker inspect` of the 33
running containers.

### B1. Names that a second project would collide on

| Kind | Where | Collides because |
|---|---|---|
| `container_name` | **Every** service in all four stacks | Engine-wide unique (A1) |
| Pinned network names | `nginx_network`, `wg_network` (network-services); `homeassistant_network` (homeassistant); `vpn` (media-services); `immich_backend`, `nextcloud_backend` (cloud) | `name:` is not project-scoped (A1) |
| `external: true` | `nginx_network` in homeassistant, media-services, cloud | A copy joins the **live** proxy network |
| Project name | `cloud` pins `name: cloud-services`; the other three take the directory name | A worktree/dev dir with the same directory names *is* the live project (CLAUDE.md §0) |

### B2. Fixed addresses and subnets (#1)

Every container has an `ipv4_address`: 172.18.0.x (nginx), 172.19.0.x (vpn),
172.20.0.x (nextcloud), 172.21.0.x (homeassistant), 172.22.0.x (immich),
172.31.0.x (wg). A copy needs **new, non-overlapping subnets**. Overlap is a
known failure here: the nebula-sync comment records `Pool overlaps` when an
automatic /16 landed on `vpn`'s subnet.

Things that depend on a specific *gateway* address and would need changing in a
copy:

- `matterjs-server` binds its API to `LISTEN_ADDRESS: 172.21.0.1`, the
  homeassistant_network gateway.
- Nextcloud's `trusted_proxies` names the `nextcloud_backend` gateway
  (172.20.0.1). That setting lives in app-editable config, not in git.
- Pi-hole's upstream is `${DNSCRYPTPROXY_STATIC_IP}#5053`.

### B3. Host ports (all bound on `0.0.0.0`)

| Stack | Host ports |
|---|---|
| network-services | 53/tcp+udp (pihole), 81 (pihole web), 80, 443 (swag), 9000 (portainer), WG UDP port (51821 on Unraid) |
| homeassistant | 8123 (HA), 8086 (influxdb), 1883 (mosquitto), 5000, 8554, 8555/tcp+udp (frigate) |
| media-services | 32400, 8324, 32469, 1900/udp, 32410–32414/udp (plex); 9696, 7878, 7879, 8989, 8990, 5055, 6767, 8085, 8686, 8687, 4533 |
| cloud | 2283 (immich), 8079 (nextcloud) |

A copy must drop these (`ports: !reset []`) or remap them. SWAG proxies Immich
and Nextcloud **by host port**, so a copy reached through the live SWAG needs
its own ports and its own proxy confs.

### B4. Host networking and macvlan

- `matterjs-server` is `network_mode: host`, with `PRIMARY_INTERFACE: br0`.
  Matter needs it: mDNS multicast plus IPv6 (homeassistant README). A second
  instance shares the host's interfaces and the same `LISTEN_ADDRESS`.
  *(inference)* A copy that reuses `matter/data` would be a second controller
  presenting the same fabric credentials to real devices. Not safe; it needs a
  fresh, empty fabric.
- A `br0` **macvlan** network exists (Unraid's custom network), but no
  container is attached to it. Nothing in the compose files uses macvlan.
- Commented out but host-mode if revived: `dhcphelper`, `wg-ipv6-helper`,
  `matter-server`, `speedtest`.

### B5. Devices

| Device | Used by | Present on host | Shareable? |
|---|---|---|---|
| USB Coral (`/dev/bus/usb`, whole bus), `detectors.coral: edgetpu/usb` | frigate (also `privileged: true`) | Yes (`18d1:9302`) | **No.** Frigate's own troubleshooting doc: when another app holds the TPU, Frigate is "unable to initialize the TPU device in use" ([edgetpu.md](https://github.com/blakeblackshear/frigate/blob/v0.18.3/docs/docs/troubleshooting/edgetpu.md)). A Coral "runs only a single instance of the model" ([object_detectors.md](https://github.com/blakeblackshear/frigate/blob/v0.18.3/docs/docs/configuration/object_detectors.md)). |
| Intel iGPU `/dev/dri/renderD128` | frigate (VAAPI) | Yes (`renderD128`, `renderD129`) | Yes in principle: render nodes take several clients *(inference)*. Costs CPU/GPU. |
| `/dev/dri` + `/dev/bus/usb` via `hwaccel.ml.yml` `openvino` | immich-machine-learning | n/a | Not active: the service `extends` `cpu: {}`, so it runs the `-openvino` image with no device. |
| Z-Wave / Zigbee USB stick | zwave-js-ui, HA `devices:` (both commented out) | **No** stick on the bus, `/dev/serial/by-id` is empty | Not a current blocker. *(inference)* A serial controller has one owner at a time. |
| UPS (CyberPower USB) | Unraid host, not a container | Yes | Not relevant. |

### B6. MQTT

- Broker: `mosquitto-mqtt`, port 1883 published to the LAN. Its config and
  ACLs are service data (not tracked).
- MQTT 3.1.1: "If the ClientId represents a Client already connected to the
  Server then the Server MUST disconnect the existing Client" [MQTT-3.1.4-2]
  ([OASIS spec](https://docs.oasis-open.org/mqtt/mqtt/v3.1.1/os/mqtt-v3.1.1-os.html)).
  A copy that connects to the **live** broker with the same client ID kicks
  production off.
- Frigate defaults: `client_id: "frigate"` ("should be unique per instance")
  and `topic_prefix: "frigate"` ("must be unique if running multiple
  instances") ([frigate/config/mqtt.py v0.18.3](https://github.com/blakeblackshear/frigate/blob/v0.18.3/frigate/config/mqtt.py)).
  The tracked config sets neither, so both are the defaults.
- Home Assistant: discovery prefix defaults to `homeassistant`; "the client ID
  must be unique"; leave it default "if you want Home Assistant to generate a
  unique ID" ([HA MQTT](https://www.home-assistant.io/integrations/mqtt/)).
  *(inference)* A staging HA on the live broker would discover, and could
  command, every real MQTT entity.
- Frigate resolves the broker by **container name** (`host: mosquitto-mqtt`).
  *(inference)* On a separate network it would find a staging broker with that
  name, or none at all. That makes the broker an isolation boundary you can
  pick, as long as the copy renames or drops `container_name`.

### B7. Cameras

- Frigate connects to the cameras directly: each camera's `detect`+`record`
  input, plus a `go2rtc` stream for Front_Door and Living_Room. That is
  already two consumers per camera.
- Frigate: "Some cameras only support one active connection," and the restream
  exists to make "a single connection open to the camera"
  ([restream.md](https://github.com/blakeblackshear/frigate/blob/v0.18.3/docs/docs/configuration/restream.md)).
  How many connections these Amcrest models accept isn't documented in-repo:
  a gap to measure.
- *(inference)* A staging Frigate can avoid the cameras entirely. It can read
  production's restream (`rtsp://<host>:8554/<camera>`), or a recorded file
  through go2rtc's `ffmpeg:` source, e.g. `ffmpeg:/media/clip.mp4`
  ([go2rtc ffmpeg](https://github.com/AlexxIT/go2rtc/blob/master/internal/ffmpeg/README.md)).
  Detection would then run on CPU/OpenVINO, since the Coral is taken.
- Recordings go to `${ARRAY_DIR}/home_nvr/frigate/storage`. A copy must not
  mount it: retention cleanup deletes files *(inference)*.

### B8. DNS / DHCP

- **DHCP: no current role.** The router does DHCP. Pi-hole's DHCP is commented
  out and `dhcphelper` is disabled (network-services README).
- **DNS: production role, and the hardest one to copy.** The router hands out
  the two Pi-holes as DNS 1/2. Unraid's Pi-hole holds host port 53, so a copy
  can't bind 53. It could bind loopback or another port, or be queried on its
  bridge address from the host *(inference)*. Real client traffic only
  exercises it if the router or a client is pointed at it.
- Standing rule: never both Pi-holes down. A Pi-hole canary on Unraid is safe
  only while the Pi's Pi-hole answers. The Pi's checkout is a second
  production host, not a staging environment.

### B9. Services with outside side effects (must be off in any copy)

| Service | Side effect of a second copy |
|---|---|
| `duckdns` | Updates the real public DNS record (same token) |
| `swag` | Issues certificates against ZeroSSL/LE rate limits (`STAGING: false`), and wants 80/443 |
| `nebula-sync` | Pushes a full config sync to the **Pi's** Pi-hole (`REPLICAS`) every hour |
| `watchtower` | "An instance without a scope will clean up other running instances" ([running-multiple-instances.md](https://github.com/containrrr/watchtower/blob/main/docs/running-multiple-instances.md)): kills the other Watchtower, and updates staging containers too |
| `portainer`, `watchtower` | Mount `/var/run/docker.sock`: full control of the live daemon |
| `wireguard` | Same peer keys / server identity if config is copied |
| `plex` | `PLEX_CLAIM` / server identity, GDM discovery on 32410–32414 and SSDP on 1900 *(inference: copied DB = same server identity)* |
| *arr apps, sabnzbd, recyclarr | Copied `config.xml` holds API keys pointing at the live indexers/downloader, and `${ARRAY_DIR}/servarr_data` is the real library: a copy would grab, move and delete real media |
| Home Assistant | Copied `.storage` means real integrations, automations, notifications and cloud accounts all act at once |
| Nextcloud / Immich | `${ARRAY_DIR}/cloud_data` and the DB data dirs are the real user files |

### B10. Paths and data

- Absolute data paths come from `.env` (`APPDATA_DIR`, `ARRAY_DIR`,
  `UPLOAD_LOCATION`, `DB_DATA_LOCATION`). A copy that reuses the live `.env`
  mounts **production data**.
- `cloud` uses relative paths (`./nextcloud/config`, `./mariadb-nc`,
  `./immich/ml/model-cache`), which resolve against the compose file's
  directory. In another checkout they point at empty directories.
  *(inference)* That's an accidental fresh instance, not a copy.
- Two engines on one data directory (e.g. two MariaDBs on `mariadb-ha/`) is
  corruption, not a test *(inference)*. A copy needs a snapshot copy of the
  data, or fixture data.

### B11. Unraid lifecycle

- Compose Manager's array-stop hook runs `compose stop` on every stack
  directory under its projects folder, which is this repo (UNRAID.md → Docker
  stacks). A staging directory placed there would be stopped with production.
  One placed elsewhere would not.
- `restart: always` / `unless-stopped` containers come back on their own when
  the array starts (UNRAID.md). A leftover staging container restarts at every
  boot unless it is removed, or given `restart: "no"`.

---

## Part C: What can and can't be validated without the real devices

### Can be validated with no real device or production traffic

- **Compose correctness**: `config -q`, `--dry-run up`, with `.env.example` and
  merged override files. Catches interpolation gaps, merge mistakes, subnet
  typos and missing keys (A4).
- **App config syntax**: HA `check_config`, Frigate `--validate-config`,
  `dnscrypt-proxy -check` (A4). Probably SWAG `nginx -t`, not verified here.
- **Container start-up and health** of an isolated copy under its own project,
  networks and subnets, with ports reset and side-effect services excluded by
  profile: databases, Immich, Nextcloud, *arr apps (on fixture data, with fake
  or no indexers), dnscrypt-proxy, a Pi-hole answering on a non-53 port,
  mosquitto. Image upgrades and DB migrations can be rehearsed on a **copy** of
  the data, which is the only rollback-safe way given A3.
- **Internal wiring**: container-name resolution, fixed addresses, ip_range,
  SWAG proxy config (on a private port and a self-signed or staging cert),
  Pi-hole → dnscrypt-proxy upstream, Frigate → MQTT with a unique
  `client_id`/`topic_prefix`.
- **Frigate pipeline** on a recorded clip or production's restream, with a CPU
  or OpenVINO detector.

### Can't be validated without production devices, traffic or identity

- **Coral EdgeTPU detection.** One process owns it, and production holds it
  (B5).
- **Real camera connections**, and whether a camera tolerates an extra
  consumer (B7). The connection limit is unmeasured.
- **Matter commissioning / control.** It needs host networking, IPv6, mDNS and
  real devices; a copy of the fabric is unsafe (B4).
- **Z-Wave / Zigbee**: no stick today; if one is added, one owner (B5).
- **LAN DNS as clients see it**: router-advertised DNS, port 53, the two-host
  Pi-hole pair, nebula-sync to the Pi (B8, B9).
- **Inbound WAN paths**: router port-forward to 443 and the WireGuard port,
  DuckDNS, real certificate issuance (B9).
- **Plex LAN discovery and client playback**, and the HA mobile app / cloud
  integrations. Both depend on the production identity.
- **Behaviour on production data at production scale**, e.g. migration time on
  the real Immich or HA database. Only approximated by a data copy, and limited
  by 4 CPUs / 15 GiB (A5).

For these, the remaining options are a **canary in production**: one service
at a time, `up --no-deps --wait`, at a low-use hour. Rollback then has to come
from a pinned previous image plus a data snapshot taken first, because
Watchtower's cleanup and one-way migrations remove the easy path back (A3).

## Open gaps (not researched here)

- The Amcrest models' maximum concurrent RTSP sessions.
- The Pi's capacity and its role as a possible staging host for
  `network-services`.
- Whether Unraid's Compose Manager or the User Scripts could run a separate
  staging projects folder.
- A Watchtower replacement, given the upstream archive.
