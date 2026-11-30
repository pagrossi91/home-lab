# Stacks and fixed addresses

Every container declared in the four stacks' `docker-compose.yml` is running, is
healthy if it has a healthcheck, and holds each fixed `ipv4_address` the compose
file gives it on every network it joins.

## Sub-features

- `fleet-running` every declared `container_name` exists and is `running`.
- `fleet-healthy` containers with a healthcheck report `healthy`.
- `fleet-fixed-ip` each declared `ipv4_address` is assigned to that container.

## How to get to it (user POV)

- Unraid web UI → Docker tab, or Portainer on `:9000`, shows each container's state.
- A user notices a service is down after a compose change or reboot.

## Driving it with verify-homelab.sh

Preconditions:

- `verify-homelab.sh doctor` passes.

- **Check the fleet.** Run `verify-homelab.sh fleet`. One `OK` line per container,
  grouped by stack in up order, e.g.
  `OK    home-assistant running health=none ips=[172.21.0.100,172.18.0.100]`.
- **New or moved address.** After the user applies a compose change, the changed
  container's line shows the new address, and every other line is still `OK`.
- **Proof.** `fleet.txt` and `summary.txt` in the run's evidence directory.

## Gotchas

- Declared addresses come from the live compose files with `.env` substituted, so
  media-services addresses (`${SONARR_STATIC_IP}` etc.) show as their real
  bridge values. Those are Docker bridge addresses and fine to quote.
- `matterjs-server` uses `network_mode: host`, so it shows `ips=[host/none]`.
- Compose silently keeps an old subnet or `ip_range` on an existing network. A
  changed range passes `fleet` until the network is recreated; check
  `docker network inspect <net>` for the range itself (see `add-service`).
- A container in `starting` health fails this check. Wait out its
  `start_period` and rerun before reporting.
- Commented-out services (gluetun, qbittorrent, …) are not declared and are not checked.
