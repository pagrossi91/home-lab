# Web services

Each service with a web UI or API answers its unauthenticated health endpoint on
its host port, with the expected status code.

## Sub-features

- `http-media` Plex, Sonarr/4K, Radarr/4K, Prowlarr, Lidarr (both), Bazarr, SABnzbd, Seerr, Navidrome.
- `http-home` Home Assistant, Frigate, InfluxDB.
- `http-cloud` Immich.
- `http-infra` Portainer, Pi-hole admin, SWAG port 80.

## How to get to it (user POV)

- Browse to `http://<LAN_IP>:<port>` on the LAN, or through SWAG at
  `https://<service>.yourdomain.duckdns.org`.

## Driving it with verify-homelab.sh

Preconditions:

- `verify-homelab.sh doctor` passes.

- **Check every endpoint.** Run `verify-homelab.sh http`. One line per endpoint,
  e.g. `OK    sonarr :8989/ping -> 200`.
- **Single service by hand.** `curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8989/ping`.
- **Proof.** `http.txt` and `summary.txt` in the run's evidence directory.

## Gotchas

- Expected codes are not all 200: InfluxDB `/ping` → 204, Pi-hole `/admin/` → 302
  (login redirect), SWAG `:80/` → 301 (HTTPS redirect).
- A ping proves the process serves HTTP. It does not prove indexers, download
  clients, or libraries work; those need the app's API key, which this skill
  does not handle.
- Nextcloud has no check: its `trusted_domains` rejects direct `IP:port`
  requests by design, so it is only reachable through SWAG by hostname.
- Mosquitto is MQTT, not HTTP; `fleet` covers it.
