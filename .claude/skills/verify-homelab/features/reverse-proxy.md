# Reverse proxy

SWAG terminates HTTPS for the DuckDNS hostname and proxies to the services. Its
nginx config is valid, and it serves the LAN-only port-80 redirect.

## Sub-features

- `swag-config-valid` `nginx -t` passes inside the `swag` container.
- `swag-http-redirect` port 80 answers `301`.
- `swag-healthy` the container healthcheck reports `healthy`.

## How to get to it (user POV)

- `https://<service>.yourdomain.duckdns.org` from inside or outside the LAN.

## Driving it with verify-homelab.sh

Preconditions:

- `verify-homelab.sh doctor` passes.

- **Validate nginx.** Run `verify-homelab.sh configs`. Line `OK    swag nginx -t exit 0`;
  raw output in `configs.txt`.
- **Redirect and health.** Run `verify-homelab.sh http fleet`. Lines
  `OK    swag :80/ -> 301` and `OK    swag running health=healthy ips=[172.18.0.99]`.
- **Proof.** `configs.txt`, `http.txt`, `fleet.txt`, `summary.txt` in the run's evidence directory.

## Gotchas

- `nginx -t` validates the files. nginx only serves a new config after the
  user reloads it (`docker exec swag nginx -s reload`). That reload changes
  the live proxy, so it is the user's call.
- HTTPS to `127.0.0.1` fails by design: the cert is for the DuckDNS name and
  unknown names are rejected. Proving a proxied route means
  `curl --resolve <name>:443:127.0.0.1 https://<name>/` with the real hostname,
  which is secret. Run it only when the user asks, and never record the
  hostname in evidence or the repo.
- SWAG's proxy confs live in its data dir, which is not tracked. The repo
  can't show what a route should be.
