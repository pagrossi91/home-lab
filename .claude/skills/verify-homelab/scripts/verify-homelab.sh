#!/usr/bin/env bash
# Read-only checks against the live homelab stacks. Never starts, stops,
# restarts, or edits anything. See ../SKILL.md.
#
#   verify-homelab.sh <check> [<check>...]
#   checks: doctor fleet http dns configs all
#
# Evidence: $HOMELAB_EVIDENCE_DIR (default /mnt/user/appdata/homelab-evidence)
#           /<UTC timestamp>-<checks>/<check>.txt, one file per check, plus
#           summary.txt. Exit code is 0 only if every requested check passed.
set -uo pipefail

LIVE=/mnt/user/appdata/homelab
STACKS=(network-services cloud homeassistant media-services)   # up order
EVIDENCE_ROOT=${HOMELAB_EVIDENCE_DIR:-/mnt/user/appdata/homelab-evidence}

# container  port  path  accepted-codes   (all unauthenticated, read-only GETs)
HTTP_ENDPOINTS=(
  "home-assistant 8123 /manifest.json 200"
  "frigate 5000 /api/version 200"
  "influxdb 8086 /ping 204"
  "immich_server 2283 /api/server/ping 200"
  "plex 32400 /identity 200"
  "sonarr 8989 /ping 200"
  "sonarr4k 8990 /ping 200"
  "radarr 7878 /ping 200"
  "radarr4k 7879 /ping 200"
  "prowlarr 9696 /ping 200"
  "lidarr-paul 8686 /ping 200"
  "lidarr-lisa 8687 /ping 200"
  "bazarr 6767 / 200"
  "sabnzbd 8085 / 200"
  "seerr 5055 /api/v1/status 200"
  "navidrome 4533 /ping 200"
  "portainer 9000 /api/status 200"
  "pihole 81 /admin/ 200,302"
  "swag 80 / 301"
)

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[ $# -ge 1 ] || usage
for c in "$@"; do case $c in doctor|fleet|http|dns|configs|all) ;; *) usage ;; esac; done
checks=("$@"); [ "$*" = all ] && checks=(doctor fleet http dns configs)

RUN_DIR="$EVIDENCE_ROOT/$(date -u +%Y%m%dT%H%M%SZ)-$(IFS=-; echo "${checks[*]}")"
mkdir -p "$RUN_DIR" || { echo "cannot create $RUN_DIR" >&2; exit 2; }

OUT=   # current evidence file
FAILS=0
log()  { printf '%s\n' "$*" | tee -a "$OUT"; }
ok()   { log "  OK    $*"; }
bad()  { log "  FAIL  $*"; FAILS=$((FAILS+1)); }

# Declared "container ip" pairs for one stack, from the live compose file.
# Only extracted fields are kept: full `compose config` output contains .env
# secrets and must never reach the evidence dir.
declared() {
  docker compose -f "$LIVE/$1/docker-compose.yml" config --format json 2>/dev/null |
    jq -r '.services | to_entries[] | .value.container_name as $c
           | ((.value.networks // {}) | to_entries | map(.value.ipv4_address // empty)) as $ips
           | "\($c) \($ips | join(","))"'
}

check_doctor() {
  log "== doctor: is the live server worth checking?"
  docker info >/dev/null 2>&1 && ok "docker daemon reachable" || { bad "docker daemon unreachable"; return; }
  [ "$(git -C "$LIVE" branch --show-current 2>/dev/null)" = main ] \
    && ok "live checkout on main ($(git -C "$LIVE" rev-parse --short HEAD))" \
    || bad "live checkout is not on main (CLAUDE.md §0)"
  local dirty; dirty=$(git -C "$LIVE" status --porcelain | wc -l)
  [ "$dirty" -eq 0 ] && ok "live checkout clean" \
    || log "  NOTE  live checkout has $dirty uncommitted change(s): running stacks may reflect them"
  for s in "${STACKS[@]}"; do
    [ -f "$LIVE/$s/.env" ] && ok "$s/.env present" || bad "$s/.env missing: compose paths will resolve wrong"
  done
  local n; n=$(docker ps -q | wc -l)
  [ "$n" -gt 0 ] && ok "$n containers running" || bad "no containers running (array stopped?)"
  dig +short +time=3 +tries=1 @127.0.0.1 example.com A | grep -q . \
    && ok "Unraid Pi-hole answers DNS" || bad "Unraid Pi-hole not answering on 127.0.0.1:53"
}

check_fleet() {
  log "== fleet: every declared container running, healthy, on its fixed addresses"
  for s in "${STACKS[@]}"; do
    log "-- $s"
    local lines; lines=$(declared "$s")
    [ -n "$lines" ] || { bad "$s: compose config produced nothing"; continue; }
    while read -r name ips; do
      local st; st=$(docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$name" 2>/dev/null)
      [ -n "$st" ] || { bad "$name: no such container"; continue; }
      local state=${st%|*} health=${st#*|}
      if [ "$state" != running ]; then bad "$name: $state"; continue; fi
      if [ "$health" != none ] && [ "$health" != healthy ]; then bad "$name: health=$health"; continue; fi
      local actual; actual=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$name")
      local missing=""
      for ip in ${ips//,/ }; do [[ " $actual " == *" $ip "* ]] || missing+=" $ip"; done
      if [ -n "$missing" ]; then bad "$name: declared$missing not assigned (has: $actual)"
      else ok "$name running health=$health ips=[${ips:-host/none}]"; fi
    done <<<"$lines"
  done
}

check_http() {
  log "== http: each web service answers its unauthenticated endpoint on localhost"
  for e in "${HTTP_ENDPOINTS[@]}"; do
    read -r name port path codes <<<"$e"
    local code; code=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://127.0.0.1:$port$path")
    [[ ",$codes," == *",$code,"* ]] && ok "$name :$port$path -> $code" \
      || bad "$name :$port$path -> $code (want $codes)"
  done
}

check_dns() {
  log "== dns: Unraid Pi-hole resolves, blocks, and its dnscrypt upstream is healthy"
  local a; a=$(dig +short +time=3 +tries=1 @127.0.0.1 example.com A | head -1)
  [ -n "$a" ] && ok "example.com resolves via Pi-hole" || bad "example.com did not resolve"
  local b; b=$(dig +short +time=3 +tries=1 @127.0.0.1 doubleclick.net A | head -1)
  [ "$b" = 0.0.0.0 ] && ok "doubleclick.net blocked (0.0.0.0)" || bad "doubleclick.net not blocked (got '${b:-nothing}')"
  local h; h=$(docker inspect -f '{{.State.Health.Status}}' dnscrypt-proxy 2>/dev/null)
  [ "$h" = healthy ] && ok "dnscrypt-proxy healthy" || bad "dnscrypt-proxy health=${h:-missing}"
}

check_configs() {
  log "== configs: running apps accept the tracked config"
  local o rc
  o=$(docker exec home-assistant python -m homeassistant --script check_config -c /config 2>&1); rc=$?
  printf '%s\n' "$o" | sed 's/\x1b\[[0-9;]*m//g' >>"$OUT"
  [ $rc -eq 0 ] && ok "home-assistant check_config exit 0" || bad "home-assistant check_config exit $rc"
  o=$(docker exec swag nginx -t 2>&1); rc=$?
  printf '%s\n' "$o" >>"$OUT"
  [ $rc -eq 0 ] && ok "swag nginx -t exit 0" || bad "swag nginx -t exit $rc"
  o=$(curl -s -m 10 http://127.0.0.1:5000/api/stats | jq -c '{cameras:(.cameras|keys),detectors:(.detectors|keys)}' 2>/dev/null)
  [ -n "$o" ] && ok "frigate loaded: $o" || bad "frigate /api/stats unreadable"
}

for c in "${checks[@]}"; do
  OUT="$RUN_DIR/$c.txt"; : >"$OUT"
  before=$FAILS
  "check_$c"
  r=PASS; [ $FAILS -gt $before ] && r=FAIL
  printf '%-8s %s\n' "$c" "$r" >>"$RUN_DIR/summary.txt"
  echo
done
echo "evidence: $RUN_DIR"
cat "$RUN_DIR/summary.txt"
[ $FAILS -eq 0 ]
