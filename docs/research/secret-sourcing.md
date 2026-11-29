# Research: secret-sourcing options for Compose and Home Assistant

Ticket: #30 (map #19). Researched 2026-11-29. **Facts and trade-offs only; no
decision.** The decision belongs to the grilling ticket this one blocks (#34).

## The problem being solved

Today every secret lives in a gitignored file that exists only in the live
checkout and the Time Capsule backup:

| File | Host | Format | Read by |
|---|---|---|---|
| `<stack>/.env` (×4, plus `homeassistant/secure-remote-access/.env`) | Unraid; Pi has `network-services/.env` | `KEY=value` | Compose interpolation |
| `network-services/pi-hole/piholeconfig.env` | both | `KEY=value` | `env_file:` |
| HA `secrets.yaml` | Unraid | YAML map | Home Assistant `!secret` |

Each has a tracked `.env.example` (or none, for `secrets.yaml`). A worktree, a
dev directory or a clean clone has none of the real files, which is one of the
constraints listed on #19. The question is where the values should come from
instead.

Every option below still has a **"secret zero"**: one credential on each
host (an access token, an age private key, a master password) that unlocks the
rest. None of them removes that credential. They differ in what it unlocks and
where it lives.

### Host facts that constrain every option

- **Unraid 7.3.3, x86_64, Compose v2.40.3** (checked on the host).
- **`/root` is a RAM disk**, and `/boot` is FAT with no exec bit; binaries are
  copied to `/usr/local/bin` at boot by `config/go` (see `UNRAID.md`, the `gh`
  CLI is already installed that way). Any CLI's config or state dir under
  `~/.config` disappears on reboot unless relocated to persistent storage or
  linked back in by `go`.
- **The array does not auto-start**; stacks are brought up by the *Docker
  Stacks Up* User Script, and Compose Manager's array-stop hook runs
  `compose stop`. Any option that supplies variables *only* to one wrapped
  `docker compose up` leaves the other invocations (stop hook, `ps`, `config`,
  manual commands) without them. Compose interpolates the whole file for every
  command, so missing variables become blanks or, with `${VAR:?}`, errors
  ([interpolation docs](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/)).
  *Inference from the docs; not tested here, because no `docker compose` was run
  for this research.*
- **The Pi is a Raspberry Pi 3B+** (`network-services/README.md`). Whether it runs
  a 32-bit (armv7/armhf) or 64-bit (arm64) OS decides which binaries work;
  check `uname -m` there. Several tools below ship **no 32-bit ARM binary**.
- **DNS:** Unraid and the Pi are the LAN's only DNS servers. A cloud-hosted
  secret store needs working DNS and WAN at the moment secrets are fetched. If
  that moment is "bringing up `network-services`", the Pi-hole being started is
  one of the resolvers. The other one, on the other host, must be answering.

### Compose's own mechanisms (apply to every option)

- **Precedence:** shell environment > `--env-file` > project `.env`. Multiple
  `--env-file` flags are allowed; later ones override earlier ones
  ([source](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/)).
  So a value injected into the shell of `docker compose` (by `bws run` or
  `sops exec-env`) overrides `.env` without a file on disk.
- **`env_file:`** long syntax supports `required: false` and `format: raw`
  (no interpolation); paths are relative to the Compose file
  ([source](https://docs.docker.com/reference/compose-file/container-spec/)).
- **`secrets:`** (top-level) take `file:` or `environment:` as a source and
  appear in the container at `/run/secrets/<name>`. They only help with images
  that read a file (the `_FILE` convention, e.g. MariaDB/Postgres
  `*_PASSWORD_FILE`). For `file:` sources Compose bind-mounts, and
  `uid`/`gid`/`mode` are "silently ignored"; they only apply to
  `environment:` sources ([use-secrets](https://docs.docker.com/compose/how-tos/use-secrets/),
  [container-spec](https://docs.docker.com/reference/compose-file/container-spec/)).
  Docker's own rationale: environment variables "are often available to all
  processes" and "can also be printed in logs". Anything passed through
  `environment:` is also visible in `docker inspect`. This is orthogonal to
  *where values are sourced*, but any migration could adopt it per service.

### Home Assistant's mechanisms

- `!secret name` resolves from `secrets.yaml` in the same folder as the
  referencing file, then parent folders up to the config root
  ([source](https://www.home-assistant.io/docs/configuration/secrets/)).
  `secrets.yaml` is a plain YAML map, so any tool that can write YAML can
  produce it.
- `!env_var NAME [default]` reads a process environment variable
  ([source](https://www.home-assistant.io/docs/configuration/yaml/)). The docs
  scope it to installs "where these values can be specified", which includes a
  Docker container whose `environment:` Compose sets. **That would make HA's
  secrets a special case of the `.env` problem**: `.env` → compose
  `environment:` → `!env_var`. Trade-offs: values then sit in `docker inspect`
  output; the UI-editor `!secret` restriction in CLAUDE.md §1 was found in the
  config view's loader. Whether `!env_var` hits the same restriction is
  **untested**.
- Secrets used in automations are visible to HA admins in the YAML and trace
  viewers either way ([source](https://www.home-assistant.io/docs/configuration/secrets/)).

---

## Option A: Bitwarden Password Manager CLI (`bw`)

The vault the user already has.

**How values get out.** `bw get password|notes|item <id-or-search>`, `--raw`
for bare output; `bw list items --search …` returns JSON
([CLI docs](https://bitwarden.com/help/cli/)). A script would hold one item per
file, e.g. a Secure Note whose notes field *is* the whole `.env`, or one
item per key with custom fields, and render files with `jq`. `bw serve`
exposes a local REST API on port 8087 as an alternative.

**Unattended auth is the catch.** `bw login --apikey` (`BW_CLIENTID` /
`BW_CLIENTSECRET`) logs in, but the docs say the API key "is not a substitute
for your master password". Vault data still needs `bw unlock`, which returns a
`BW_SESSION` key. Unattended unlock means `--passwordenv` / `--passwordfile`,
i.e. **the master password stored on the server**. That credential unlocks the
entire personal vault, not just homelab secrets. There is no per-machine,
read-only, scoped credential in Password Manager.

**State on disk.** The CLI keeps its (encrypted) data in `data.json` under
`$BITWARDENCLI_APPDATA_DIR`, else `$XDG_CONFIG_HOME/Bitwarden CLI`, else
`~/.config/Bitwarden CLI`
([source: `service-container.ts`](https://github.com/bitwarden/clients/blob/main/apps/cli/src/service-container/service-container.ts)).
On Unraid that default is the RAM disk, so it must be pointed at persistent
storage or re-login happens every boot.

**Boot / offline.** `bw sync` pulls from the server. The docs **do not say**
whether `bw unlock` / `bw get` work against the cached `data.json` with no
network ([CLI docs](https://bitwarden.com/help/cli/),
[offline article](https://bitwarden.com/help/using-bitwarden-offline/), which
covers apps only). Treat this as unknown until tested.

**Binaries.** Native zips for linux x64 and **linux arm64** (current release
`cli-v2026.11.1`); otherwise `npm install -g @bitwarden/cli`
([releases](https://github.com/bitwarden/clients/releases)). A 32-bit Pi
would need Node + npm.

**Cost.** Included in the existing account (CLI is free on all plans).

**Clean clone.** Install `bw`, log in, unlock, run the render script. Needs the
master password (or API key + password) on the host.

**Self-hosting.** Works against Vaultwarden (`bw config server <url>`).

**Public-repo fit.** Nothing secret in git; only item IDs/names in the render
script. The `.env.example` files stay as the shape documentation.

---

## Option B: Bitwarden Secrets Manager CLI (`bws`)

A separate Bitwarden product built for machines.

**Model.** Secrets (key + value + note) live in **projects**; a **machine
account** gets read or read/write access to chosen projects and authenticates
with an **access token** (`BWS_ACCESS_TOKEN` or `-t`)
([CLI docs](https://bitwarden.com/help/secrets-manager-cli/)). That gives a
scoped, revocable, per-host credential: e.g. a token for the Pi that can read
only a `network-services` project.

**How values get out.**
- `bws secret list [project-id] -o env` prints `KEY=VALUE` (non-POSIX keys
  commented out); `-o json|yaml|table|tsv` also exist. The `env` output maps
  straight onto `.env`, and `json` → `jq` can render HA's `secrets.yaml`.
- `bws run [--project-id <id>] [--no-inherit-env] -- 'docker compose up -d'`
  injects secrets as environment variables of the child process, with no file
  written. See the stop-hook caveat above.
- Keys are flat per project, so per-stack files map naturally to one project
  per stack (or per host). The Free plan caps projects at 3 (below), so a
  4-stack + HA + Pi split doesn't fit one-to-one.

**State on disk.** Config in `~/.config/bws/config`; an encrypted **state
file** caching auth tokens in `~/.config/bws/state` (movable with
`bws config state-dir`). The docs say it exists to reduce rate limiting, and
warn that a revoked token may keep working until the cached session expires
([source](https://bitwarden.com/help/secrets-manager-cli/)). On Unraid both
paths default to the RAM disk.

**Boot / offline.** The docs describe no offline mode: the state file caches
*auth*, not secret values. If bitwarden.com is unreachable, `bws` fails, so any
offline behaviour has to come from the wrapper (e.g. keep the last rendered
file). The docs also warn that many sessions from one IP in a short time can be
rate-limited.

**Binaries.** `bws-v2.1.0`: static-friendly builds for
`x86_64-unknown-linux-{gnu,musl}` and `aarch64-unknown-linux-{gnu,musl}`, plus
an image `ghcr.io/bitwarden/bws` (amd64, arm64)
([releases](https://github.com/bitwarden/sdk-sm/releases)). **No armv7
build**, so a 32-bit Pi OS has no official binary or image.

**Cost.** Requires an **organization**; the Free org plan gets Secrets Manager
with **2 users, 3 projects, 3 machine accounts**
([plans](https://bitwarden.com/help/secrets-manager-plans/)). Teams is $6 and
Enterprise $12 per user/month, with 20/50 machine accounts
([pricing](https://bitwarden.com/pricing/business/)). Two hosts fit in 3 machine
accounts.

**Self-hosting.** Official self-hosted Bitwarden server only. **Vaultwarden
does not and will not support it**: the request was closed *not planned*
because the code sits under Bitwarden's licensed directory
([vaultwarden#3793](https://github.com/dani-garcia/vaultwarden/issues/3793)).

**Clean clone.** Install `bws`, drop the host's access token in a root-only file,
render or `bws run`.

**Public-repo fit.** Nothing secret in git. Project/secret UUIDs in scripts are
not secret, but they are identifiers.

---

## Option C: SOPS + age (encrypted files in the repo)

**Model.** Secret files are committed **encrypted**. SOPS encrypts each
**value** and leaves **keys in cleartext**, for YAML, JSON, ENV (dotenv), INI;
binary files are encrypted whole
([common operations](https://github.com/getsops/docs/blob/main/content/en/docs/usage/common-operations/_index.md)).
A MAC covers the file, so editing outside `sops` breaks integrity unless
`--mac-only-encrypted` is set. A `.sops.yaml` `creation_rules` block lists
the age recipients per path
([age identities](https://github.com/getsops/docs/blob/main/content/en/docs/usage/identities/age/_index.md)).

**How values reach the files.**
- Render: `sops decrypt --output .env stack/.env.sops` (format from the
  filename or `--input-type dotenv`). `secrets.yaml` round-trips natively as YAML.
- No file: `sops exec-env stack/.env.sops 'docker compose up -d'` (env of the
  child only), or `sops exec-file` (FIFO by default, `--no-fifo` for a temp file)
  ([advanced](https://github.com/getsops/docs/blob/main/content/en/docs/usage/advanced/_index.md)).
  Same stop-hook caveat as `bws run`.
- Edit: `sops edit file` decrypts to `$EDITOR` and re-encrypts.
- Review: a `.gitattributes` `diff=sopsdiffer` + `git config
  diff.sopsdiffer.textconv "sops decrypt"` shows cleartext diffs locally
  ([source](https://github.com/getsops/docs/blob/main/content/en/docs/usage/common-operations/_index.md)).
  On GitHub, PR diffs show ciphertext only, with key names readable.

**Key location ("secret zero").** `$XDG_CONFIG_HOME/sops/age/keys.txt`, else
`~/.config/sops/age/keys.txt`; overrides `SOPS_AGE_KEY_FILE`, `SOPS_AGE_KEY`,
and **`SOPS_AGE_KEY_CMD`** (a command that prints the key). SSH ed25519/RSA keys
also work as recipients/identities
([source](https://github.com/getsops/docs/blob/main/content/en/docs/usage/identities/age/_index.md)).
`SOPS_AGE_KEY_CMD` is the hook for a **hybrid**: keep the age private key as a
Bitwarden item and have the command fetch it with `bw`/`bws`, so the only
long-lived host secret becomes the Bitwarden credential, while day-to-day
values live in git.

**Multiple hosts.** One recipient per host (Unraid key, Pi key, a personal
key). `sops updatekeys` adds/removes recipients; `sops rotate` re-encrypts with
a new data key, recommended after removing a recipient
([key management](https://github.com/getsops/docs/blob/main/content/en/docs/usage/key-management/_index.md)).
A Pi recipient could be limited to the files it needs via path rules.

**Boot / offline.** Decryption is purely local: no network, no service, no
rate limit. Works whenever the key file and the checkout are present.

**Binaries.** SOPS `v3.13.3`: `linux.amd64`, `linux.arm64` (+ deb/rpm). **No
32-bit ARM binary** ([releases](https://github.com/getsops/sops/releases)); a
32-bit Pi would need a Go build. age `v1.3.2` ships `linux-amd64`,
`linux-arm64` and `linux-arm` ([releases](https://github.com/FiloSottile/age/releases)).
Both are single static Go binaries, which suit Unraid's copy-from-`/boot`
pattern. Free, open source (SOPS is MPL-2.0, a CNCF Sandbox project).

**Public-repo fit: the big trade-offs.**
- **Ciphertext is published forever** (§5: no history rewrite, PR refs
  persist). If an age private key ever leaks, *every historical version* of
  every file encrypted to it decrypts. Removing the recipient doesn't help old
  commits; the only remedy is rotating every secret that was in them. That is
  the same "rotation is the defence" stance §5 already takes.
- **Key names are public.** `DUCKDNS_TOKEN`, `amcrest_ip_frontdoorbell` etc.
  are visible. (They are already public via `.env.example`.)
- **Harvest-now-decrypt-later:** age 1.3.0 added hybrid post-quantum
  recipients (`age1pq1…`, ML-KEM-768 + X25519,
  [release notes](https://github.com/FiloSottile/age/releases/tag/v1.3.0)), and
  SOPS 3.12.0 added support for hybrid PQ age identities
  ([changelog](https://github.com/getsops/sops/blob/main/CHANGELOG.md)).
  Classic X25519 recipients are the default.
- Encrypted files would need explicit `!` allow rules in `.gitignore`, and the
  backstop block must not re-ignore them (it lists secret patterns).
- **`.env.example` parity:** a SOPS `.env` file already shows every key in
  order. It could make the `.env.example` files redundant, or generate them,
  though comments and placeholder values would need a home.

**Clean clone.** Clone, put the age key in place (from Bitwarden or the
backup), run the render script. The checkout carries the values; nothing else
is fetched.

---

## Other contenders

**Plain `age`-encrypted files (no SOPS).** `age -d -i key .env.age > .env`.
Simpler and one binary (with a `linux-arm` build), but whole-file opacity: no
readable diffs, no key names, no partial edits, no recipient management beyond
re-encrypting.

**git-crypt.** Transparent encrypt-on-commit via git filters (GPG or a symmetric
key). Its own README warns that it "does not support revoking access … (no
support for rotating the key)", doesn't hide file names, sizes or *when* a file
changes, and that its filter model "was not designed with encryption in mind"
([README](https://github.com/AGWA/git-crypt)). Combined with §5's permanent
history, no key rotation is a poor fit.

**Infisical.** Open-source (MIT) secrets platform, free to self-host; cloud
Free plan: 5 identities (human + machine combined), unlimited projects, 3
environments ([pricing](https://infisical.com/pricing)). A `bws` peer with more
headroom on projects, but it's a new account and vendor beside Bitwarden, and
self-hosting would put a database-backed service in the stacks whose secrets
it serves.

**Self-hosted Vaultwarden.** Makes Option A independent of the internet, but
not of the server it runs on (chicken-and-egg at boot if it runs in these
stacks), and excludes Option B (above).

**Status quo + backup.** Keep gitignored files, restore them from the Time
Capsule backup, and copy them into worktrees/dev dirs by script. Zero new
tooling. It doesn't help a clean clone without the backup, and it doesn't make
values reviewable.

---

## Comparison

| | `bw` (Password Manager) | `bws` (Secrets Manager) | SOPS + age |
|---|---|---|---|
| Where values live | Bitwarden cloud vault | Bitwarden cloud, per project | Git (encrypted), cleartext keys |
| Host credential ("secret zero") | Master password (+ API key): unlocks **whole vault** | Per-host access token, scoped, revocable | age private key per host |
| Needs network to deploy | Yes; cached-vault offline use undocumented | Yes; no offline mode documented | No |
| Writes files to disk | Script renders them | `-o env` render, or `bws run` (no file) | `decrypt --output`, or `exec-env` (no file) |
| HA `secrets.yaml` | Render via `jq` | Render via `-o json`/`yaml` + `jq` | Native YAML, encrypted in place |
| Linux binaries | x64, arm64 (else npm) | x86_64, aarch64 (gnu/musl), image | amd64, arm64 (age also arm) |
| 32-bit Pi OS | npm only | **none** | build from source (age has binary) |
| Cost | Existing plan | Free org: 2 users / 3 projects / 3 machine accounts | Free |
| Change review in PRs | No (values outside git) | No (values outside git) | Ciphertext + key names; local textconv diff |
| Revoke a host | Change master password / API key (affects all) | Revoke that token (cache may linger) | Remove recipient + `rotate` + rotate the secrets (old commits stay decryptable) |
| Public-repo exposure | None in git | None in git | Ciphertext permanently public |
| New moving parts | `bw`, render script, data dir off RAM disk | `bws`, org + projects, tokens, state dir off RAM disk | `sops`, `age`, `.sops.yaml`, gitignore rules, key distribution |

## Open questions to settle before deciding (testable)

1. Pi OS: `uname -m` on the Pi: armv7l rules out official `bws` and SOPS binaries.
2. Does `bw unlock` + `bw get` work from cached `data.json` with the network down?
3. Does `!env_var` in HA behave in the UI-managed files the way `!secret` does?
4. Which Compose invocations (stop hook, Stacks Up/Down, manual) would run
   without injected variables, if a no-file (`run` / `exec-env`) approach were chosen?
5. Is there a secret besides `.env`, `piholeconfig.env` and `secrets.yaml` that
   a clean rebuild needs (e.g. files under service config dirs), and does it fit
   key=value at all? SOPS binary mode handles whole files; the Bitwarden options
   would need attachments or notes.
