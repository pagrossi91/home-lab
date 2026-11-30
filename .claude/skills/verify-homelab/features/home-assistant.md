# Home Assistant config

Home Assistant accepts the tracked YAML under `homeassistant/config/`, its UI is
up, and the automations editor loads.

## Sub-features

- `ha-config-valid` `check_config` passes on the live `/config`.
- `ha-ui-up` the frontend answers on `:8123`.
- `ha-automations-panel` the automations editor endpoint returns 200, not 500.

## How to get to it (user POV)

- Browse to `http://<LAN_IP>:8123`. Settings → Automations & Scenes lists the
  `automation ui` and `automation manual` sets.

## Driving it with verify-homelab.sh

Preconditions:

- `verify-homelab.sh doctor` passes and `fleet` shows `home-assistant` running.

- **Validate the YAML.** Run `verify-homelab.sh configs`. Line
  `OK    home-assistant check_config exit 0`; the raw output is in `configs.txt`.
- **UI up.** Run `verify-homelab.sh http`. Line `OK    home-assistant :8123/manifest.json -> 200`.
- **Automations panel.** Needs a long-lived token, which this skill does not
  hold. If the user supplies one in `$HA_TOKEN` (never in evidence), run
  `curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $HA_TOKEN" http://127.0.0.1:8123/api/config/automation/config/<id>`
  for an `id:` from `automations.yaml`; expect `200`. Without a token, report
  this sub-feature as not verified.
- **Proof.** `configs.txt`, `http.txt`, `summary.txt` in the run's evidence directory.

## Gotchas

- `check_config` validates what is on disk. HA only uses the new YAML after
  the user reloads or restarts it. A passing check proves the file is valid,
  not that HA has loaded it.
- A `!secret` in `automations.yaml`, `scripts.yaml` or `scenes.yaml` passes
  `check_config` and the automations still run, but the editor returns HTTP 500
  (CLAUDE.md §1). Grep for it: `grep -n '!secret' homeassistant/config/{automations,scripts,scenes}.yaml`
  must print nothing.
- `check_config` takes about 10 s. Don't run it in a tight loop.
