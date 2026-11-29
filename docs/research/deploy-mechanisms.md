# Research: deploy mechanisms for Compose stacks from git

Research for [#31](https://github.com/pagrossi91/home-lab/issues/31), part of the
map [#19](https://github.com/pagrossi91/home-lab/issues/19). This page records facts
and trade-offs only. It makes **no decision**: a later grilling ticket chooses.

Researched 2026-11-29, against each tool's own docs and source code at the
versions listed. Anything not confirmed from a primary source is marked
*unverified*.

## Contents

- [The starting point](#the-starting-point)
- [What any mechanism has to cope with](#what-any-mechanism-has-to-cope-with)
- [Summary table](#summary-table)
- [1. Plain `git pull` in the live checkout](#1-plain-git-pull-in-the-live-checkout)
- [2. A checkout pinned to tags](#2-a-checkout-pinned-to-tags)
- [3. Compose Manager Plus git stacks (Unraid plugin)](#3-compose-manager-plus-git-stacks-unraid-plugin)
- [4. Komodo](#4-komodo)
- [5. Portainer stacks from git](#5-portainer-stacks-from-git)
- [6. Doco-CD](#6-doco-cd)
- [7. Dockhand](#7-dockhand)
- [8. Others looked at briefly](#8-others-looked-at-briefly)
- [Rollback: what no mechanism gives you](#rollback-what-no-mechanism-gives-you)
- [What CI/CD would and wouldn't add](#what-cicd-would-and-wouldnt-add)
- [Open questions for the decision ticket](#open-questions-for-the-decision-ticket)

---

## The starting point

Facts from this repo that every option below is measured against:

- **"Docker Stacks Up" is not a third-party tool.** It is one of this server's own
  User Scripts. It calls `start_stacks` from `/boot/config/homelab-stacks.sh`, which
  runs `docker compose up` on each stack directory in order
  ([UNRAID.md → Shared stack functions](../../UNRAID.md#shared-stack-functions)). It
  has no git awareness: it deploys whatever the working tree holds.
- **The installed Compose Manager is the original `dcflachs/compose_plugin`**, which
  is **archived** on GitHub (read-only since 2025-11). Its only role here is the
  array-stop hook that runs `compose stop` on the stacks
  ([UNRAID.md → Rebooting](../../UNRAID.md#rebooting-without-docker-stacks-downup)).
  Its maintained fork, **Compose Manager Plus** (`mstrhakr/compose_plugin`), now has
  git stacks; see [§3](#3-compose-manager-plus-git-stacks-unraid-plugin).
- **Service data lives inside the working tree.** Bind mounts take two forms in the
  tracked compose files:
  - **Relative** (`./nextcloud/config`, `./mariadb-nc`, `./immich/ml/model-cache`
    in `cloud/`). They resolve against wherever the compose file sits, so any tool
    that deploys from a *different* directory moves them.
  - **`${APPDATA_DIR}/<service>`** (all of `media-services/`, parts of the others).
    These are absolute once `.env` is read, so they keep pointing at the same host
    folder whichever directory the compose file is deployed from.
- **Secrets live in each stack's gitignored `.env`**, plus Home Assistant's
  `secrets.yaml`. Bitwarden is the password manager.
- **Portainer CE already runs** in `network-services` (on both hosts, since the
  stack is shared), and so does **Watchtower** (`containrrr/watchtower:latest`),
  which updates images outside git. `containrrr/watchtower` was **archived** on
  GitHub in 2025-12.
- **Two hosts:** Unraid (Slackware-based, no systemd, root filesystem in RAM) runs
  all four stacks; the Pi (Raspberry Pi OS, systemd) runs `network-services`. Never
  both Pi-holes down at once.

## What any mechanism has to cope with

These hold whatever tool is chosen, so they are worth separating from the
tool comparison:

1. **A deploy is a working-tree change.** Moving a checkout from commit A to B
   deletes every file tracked in A and absent from B, even if it is now gitignored.
   That is how the 2026-10-08 pull deleted the Recyclarr config (#15). Git *does*
   refuse to overwrite an untracked file that B would create ("untracked working
   tree files would be overwritten"), and leaves other untracked/ignored files
   alone. So the hazard is specifically "un-tracking a file that a service still
   uses". ([git-checkout](https://git-scm.com/docs/git-checkout),
   [git-read-tree "Two Tree Merge"](https://git-scm.com/docs/git-read-tree#_two_tree_merge))
2. **`docker compose up` recreates only services whose definition changed.** A
   commit that edits only a mounted config file takes effect only when that
   container restarts or is force-recreated
   ([docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/):
   `--force-recreate`, `--no-recreate`). Each tool below handles this differently.
3. **Standalone Compose has no rollback.** `deploy.rollback_config` applies to Swarm
   only ([Compose Deploy Specification](https://docs.docker.com/reference/compose-file/deploy/#rollback_config)).
   "Rollback" for every option here means "deploy an older commit".
4. **The controller must not depend on what it deploys.** A GitOps agent that runs
   inside `network-services`, or behind SWAG/Pi-hole, can't redeploy the stack it
   lives in cleanly if that stack breaks.

---

## Summary table

| | Working tree / untracked data | Rollback | Multi-host | Secrets | Unraid fit | Upkeep |
|---|---|---|---|---|---|---|
| **1. `git pull`** | Deploys in the live tree; deletes un-tracked files (#15) | `git checkout <old>` then up | One checkout per host, driven separately | `.env` on disk, unchanged | Native | Nothing new; manual diligence |
| **2. Tags** | Same tree, same delete hazard per move | Check out the previous tag | Same as 1; tag gives both hosts one named target | Same as 1 | Native | Tag + release notes per deploy |
| **3. Compose Manager Plus** | Own clone per stack; never deletes untracked files; refuses a deploy that would overwrite one | `deploy --commit <id>`; auto-reverts if a pre-`up` check fails | **Unraid only** | Stack-folder `.env`, outside the clone; checks `.env.example` keys | Native plugin | Replace archived plugin; per-stack config; Pi needs something else |
| **4. Komodo** | Clones into Periphery's dir; `git checkout -f` + `pull --rebase --force`; untracked survive, **Reclone deletes the folder** | Pin `commit`, redeploy | Core + one Periphery per host (built for it) | Komodo variables/secrets (UI, Core or Periphery config), written to `.env` | Periphery as container; root dir must be off RAM | Core + MongoDB/FerretDB to run and back up |
| **5. Portainer** | Clones into its own data volume; relative binds need **Business Edition** | No git-stack rollback documented; change ref and redeploy | Agents / Edge agents | Env vars set in Portainer UI, or `stack.env` | Runs today | Already present; CE limits relative paths |
| **6. Doco-CD** | Immutable export **per revision**; relative-bind data "will be lost" on next revision | Set `reference` to a tag/SHA; old artifacts cached | One instance via Docker contexts (SSH), or one per host | SOPS, or external providers incl. Bitwarden vault | Container | Small; config in `.doco-cd.yml` in the repo |
| **7. Dockhand** | Fresh clone on every sync, then copies the compose folder into its own stack dir; deletes only files it wrote that nobody changed; relative-bind data in the stack dir survives | No commit pin; per-stack branch override; every deploy recorded | Hawser agent per host (MIT), standard or outbound-only edge mode | DB-stored vars (secret flag), SOPS (age), or providers incl. Bitwarden **Secrets Manager** | Container; Community Apps templates exist | One container (SQLite) + agent; one main developer; source-available (BSL 1.1), free for home labs |

---

## 1. Plain `git pull` in the live checkout

What runs today: change on a branch in a worktree, merge on GitHub, then
`git pull --ff-only` in `/mnt/user/appdata/homelab` and on the Pi, then Docker
Stacks Up (or `docker compose up -d` per stack). CLAUDE.md §0.

- **Working tree.** The deploy *is* the live tree. Untracked service data survives
  a pull unless the incoming commit un-tracks a file (fact 1 above); the §0
  pre-pull `git diff --diff-filter=D` check exists for exactly that. Uncommitted
  edits in the live tree are deployed too, so the tree can drift from `main`
  unnoticed.
- **Rollback.** `git checkout <old-sha> -- <stack>/` or a revert commit, then
  `docker compose up -d`. Same delete hazard in reverse.
- **Multi-host.** Each host pulls on its own; nothing coordinates order or the
  Pi-hole rule except the person (or a script) running it.
- **Secrets.** Unchanged: `.env` and `secrets.yaml` stay on disk beside the
  compose files.
- **Unraid.** Native; already scripted.
- **Upkeep.** No new software. The cost is procedural: remembering the
  pre-pull check, not editing in place, pulling both hosts.
- **Automating it.** A User Script (Unraid) and a cron job or systemd timer (Pi)
  that fetches, runs the delete check, aborts on any hit, `pull --ff-only`, then
  `compose up` is a home-grown pull-based GitOps loop. Every tool below is a
  more careful version of this.

## 2. A checkout pinned to tags

Same live checkout, but it only ever moves to an annotated tag (`v2026.12.01`, say)
with `git checkout --detach <tag>` (or `git switch --detach`), instead of
following `main`.

- **What a tag adds.** A name for "what's deployed" that both hosts can be moved
  to, and a place for the change log. GitHub Releases are a tag plus notes
  ([About releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases));
  `gh release create` scripts them.
- **What it doesn't change.** Each move is still a working-tree rewrite with the
  same delete hazard and the same pre-move check. Data still sits in the tree.
- **Rollback.** Check out the previous tag. This is the main gain over option 1:
  "last known good" has a name.
- **Detached HEAD** means `git pull` no longer works in that checkout and
  `git status` shows "HEAD detached at …"; the deploy script needs
  `git fetch --tags` + `git checkout <tag>`
  ([git-checkout, detached HEAD](https://git-scm.com/docs/git-checkout#_detached_head)).
- **Upkeep.** One tag (and optionally release notes) per deploy. For one
  maintainer, the question is whether a named release earns that over a commit
  SHA, which already identifies a version exactly.
- **Variant: one directory per release** (e.g. `git worktree add
  /mnt/.../releases/<tag> <tag>` and switch a symlink). Each release is
  immutable and rollback is a symlink flip, but it only works once service data
  and `.env` live outside the release directory, and Compose project names
  must be pinned (`name:` in each file) or they change with the directory.
  This is what Doco-CD does internally ([§6](#6-doco-cd)).

## 3. Compose Manager Plus git stacks (Unraid plugin)

Maintained fork of the plugin already installed: `mstrhakr/compose_plugin`,
latest release v2026.11.16; git stacks are in stable releases since at least
v2026.10.27. Primary source: its
[git-stacks.md](https://github.com/mstrhakr/compose_plugin/blob/main/docs/git-stacks.md).
The archived original
([`dcflachs/compose_plugin`](https://github.com/dcflachs/compose_plugin)) has no git
support.

- **Working tree.** "Compose Manager keeps a clone of the repository on your
  server", by default under `/mnt/user/appdata/compose.manager/git/<stack>-<id>`,
  **one clone per stack** of the whole repo. The stack's `.env`, settings and
  deploy state live in the stack folder, "never inside the clone, so pulling new
  commits never touches them."
- **Untracked data.** "Files that are not part of the repository, such as data a
  container wrote into the clone, are never removed or overwritten, whether
  `.gitignore` lists them or not. If a new commit would put a file where one of
  them is, the deploy stops instead." Hand edits to tracked files in the clone
  stop the next deploy; `--save-local-changes` saves them as a patch first.
  The docs still advise: "Data a container writes should never live in the
  clone." Relative binds (`./config`) "will point inside the clone after the
  move"; absolute ones "keep working unchanged".
- **Checks before deploy.** Every deploy runs `docker compose config` with the
  stack's `.env`, and stops if a variable is unset, if the repo's `.env.example`
  lists a name missing from `.env`, if an external network is missing, if a
  `container_name` or published port is taken, or a bind source path looks
  wrong. `deploy --dry-run` runs the checks and shows the config diff.
- **Rollback.** "If anything before `up` fails, the previous commit is put back
  and your containers are exactly as they were." A failure *during* `up` is not
  rolled back; it is recorded as failed and auto-deploys pause. Manual rollback:
  `compose-git deploy <stack> --commit <full id>`.
- **Config-only changes.** By default, a commit that changes anything in the
  stack's folder recreates every container in that stack, so config edits take
  effect (switchable per stack).
- **Automation.** Per stack: Off / Notify / Deploy, checked every 15 minutes
  from the plugin's cron. A commit counts only if it touches that stack's folder.
  A deploy triggered while the stack is stopped is skipped. CLI `compose-git`
  covers every action, so it is scriptable.
- **Multi-host.** Unraid plugin only. The Pi needs a different mechanism.
- **Secrets.** The stack-folder `.env` is used first; a committed `.env` only if
  none exists; "they are not merged." No secret-manager integration.
- **Unraid fit.** Native: refuses paths not on a mounted disk/pool/share (which
  would land in RAM), and never writes while the array is stopped.
- **Upkeep / risk.** A plugin swap (Compose Manager Plus "replaces" the old one
  when installed over it, per its
  [forum thread](https://forums.unraid.net/topic/197334-plugin-compose-manager-plus)).
  The git feature is young (written from 2026-10) and has a single main
  maintainer. Its array-stop hook would need re-checking against what UNRAID.md
  documents. Limitations listed: no submodules or LFS, self-signed HTTPS refused,
  deleting a git stack leaves its clone behind.
- **Fit with this repo's layout.** The four stacks would become four git stacks
  pointing at `cloud/docker-compose.yml` etc. in one repo. `${APPDATA_DIR}` binds
  keep working; the three relative binds in `cloud/` would need to become
  absolute. The stack project names must match the running ones (`cloud-services`
  is pinned by `name:`; the other three come from directory names today).

## 4. Komodo

`moghtech/komodo`, v2.3.4 (2026-10-22), about 13k GitHub stars. Docs are the
[docsite sources](https://github.com/moghtech/komodo/tree/main/docsite/docs) in the
repo; behaviour below is also checked against the Rust source.

- **Architecture.** Core ("web server hosting the API and browser UI") plus a
  Periphery agent on each server, connected over an authenticated websocket.
  Core needs **MongoDB, or FerretDB on Postgres**
  ([setup](https://github.com/moghtech/komodo/blob/main/docsite/docs/setup/index.mdx)).
- **Three ways to source a Stack:** written in the UI, **files on the host**, or
  a git repo ([compose.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/deploy/compose.md)).
  "Files on the host" just runs compose on existing files, so it can wrap the
  current live checkout with no git handling at all.
- **Working tree (git mode).** Periphery clones into its `stack_dir` /
  `repo_dir` under `root_directory` (default `/etc/komodo`), which "must be the
  same inside and outside the container"
  ([periphery.compose.yaml](https://github.com/moghtech/komodo/blob/main/compose/periphery.compose.yaml)).
  An update runs `git fetch --all --prune`, `git checkout -f <branch>`,
  `git pull --rebase --force origin <branch>`, and `git reset --hard <commit>`
  when a commit is pinned
  ([lib/git/src/pull.rs](https://github.com/moghtech/komodo/blob/main/lib/git/src/pull.rs)).
  Untracked files therefore survive, but files tracked-then-removed are deleted
  (same as option 1) and local edits are discarded. With the **Reclone** option,
  "the repo folder will be deleted and recloned instead", which would take any
  service data inside it
  ([stack.rs](https://github.com/moghtech/komodo/blob/main/client/core/rs/src/entities/stack.rs)).
- **`.env` handling.** The Stack's `environment` field is written to
  `env_file_path` (default `.env`) in the run directory, **replacing that file**;
  when the field is empty, an existing `.env` on the host is used as-is
  ([lib/environment/src/lib.rs](https://github.com/moghtech/komodo/blob/main/lib/environment/src/lib.rs)).
- **Secrets.** Variables interpolated with `[[NAME]]`, stored in Komodo's DB
  (with a "secret" flag that hides values in logs), or in Core's or Periphery's
  config file; Periphery-side secrets "are never exposed to the network"
  ([variables.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/configuration/variables.md)).
  No Bitwarden integration; the docs point to a dedicated secret manager for
  anything beyond this.
- **Triggers.** GitHub webhooks to `/listener/github/stack/<id>/deploy`
  ([webhooks.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/automate/webhooks.md)).
  A webhook needs Core reachable from GitHub, i.e. exposed publicly; otherwise
  schedules/procedures. "Poll for updates" / "Auto update" are about **image
  digests**, not git (would overlap Watchtower)
  ([auto-update.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/deploy/auto-update.md)).
  Procedures run executions in stages, which could encode stack order and the
  Pi-hole rule.
- **Resource Sync.** Komodo's own config (servers, stacks) can be declared in TOML
  in the repo, diffed and applied with confirmation, or written back from the UI
  as commits ("Managed Mode")
  ([sync-resources.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/automate/sync-resources.md)).
- **Rollback.** Pin `commit` on the Stack and redeploy. No automatic revert.
- **Multi-host.** Its core design: one Core, a Periphery per host. If Core runs on
  Unraid, deploying to the Pi depends on Unraid being up (running containers
  are unaffected).
- **Importing existing projects** works by matching compose project name
  ([compose.md](https://github.com/moghtech/komodo/blob/main/docsite/docs/deploy/compose.md)).
- **Unraid fit.** systemd is "the recommended and simplest method to run
  Periphery" ([connect-servers.mdx](https://github.com/moghtech/komodo/blob/main/docsite/docs/setup/connect-servers.mdx)),
  and Unraid has no systemd, so Unraid would use the container. `/etc` is RAM on
  Unraid, so `PERIPHERY_ROOT_DIRECTORY` must point at the array or a pool. The Pi
  can use systemd.
- **Upkeep.** The most moving parts here: Core, a database to run and back up,
  agents on both hosts, version bumps across all three. Also the broadest
  feature set (UI, alerts, terminals, builds).

## 5. Portainer stacks from git

Portainer CE 2.45.4 (2026-11-18) already runs here. Sources:
[Add a new stack](https://docs.portainer.io/user/docker/stacks/add),
[Edit a stack](https://docs.portainer.io/user/docker/stacks/edit),
[Relative paths](https://docs.portainer.io/advanced/relative-paths).

- **Deploy from git.** Pick a git source, a reference (branch), the compose path
  and optional extra compose files. **GitOps updates** by polling at a fetch
  interval or by a webhook URL. **Force redeployment** redeploys on every
  interval "overwriting any changes that have been made in the local
  environment."
- **Working tree.** The docs don't state where CE clones the repo. A Portainer
  discussion shows bind sources resolving under `/data/compose/<id>/…`, i.e.
  inside Portainer's own data volume, which is why relative binds break
  ([discussion #9795](https://github.com/orgs/portainer/discussions/9795),
  *not official docs*).
- **Relative path volumes.** "This feature is only available in Portainer
  Business Edition." With it, an unpacker container clones into
  `<your path>/portainer-compose-unpacker/stacks/<stack>/`; "the file and
  directory structure for that stack are removed" when the stack is removed.
  On CE, the relative binds in `cloud/` would need to become absolute;
  `${APPDATA_DIR}` binds would work.
- **Secrets.** Environment variables entered in Portainer (individually or by
  loading a `.env`), referenced from compose or via `env_file: stack.env`. They
  then live in Portainer's database, not in a file you control.
- **Rollback.** No rollback is documented for git stacks (the Version dropdown is
  for web-editor stacks only). Change the reference and redeploy.
- **Multi-host.** Portainer Agent or Edge Agent per host, managed from one
  server.
- **Existing stacks.** Stacks started by `docker compose` outside Portainer can't
  be adopted as git stacks; they'd be recreated as new Portainer stacks
  (*unverified against current docs*; the stacks page doesn't say).
- **Unraid fit.** Already running. But it lives in `network-services`, one of the
  stacks it would deploy (fact 4).
- **Upkeep.** No new software. Stack definitions live in Portainer's DB, not the
  repo; the controller is a UI, so the "every step scriptable" constraint leans on
  its API.

## 6. Doco-CD

`kimdre/doco-cd`, v0.138.0 (2026-11-26), about 1.8k stars, very active.
Docs: [doco.cd](https://doco.cd/latest/).

- **Shape.** One small distroless container with the Docker socket mounted
  ([Getting Started](https://doco.cd/latest/Getting-Started/)). Config is a
  `.doco-cd.yml` in the repo root; several stacks go in one file as separate YAML
  documents, each with `name` and `working_dir`
  ([Deploy Settings](https://doco.cd/latest/Deploy-Settings/)). Triggers: webhook
  or cron-scheduled polling ([Poll Settings](https://doco.cd/latest/Poll-Settings/)).
- **Working tree.** Git sources go into a bare `mirror/`, "never checked out
  directly"; each revision is exported to `artifacts/<revision>/`, an
  "immutable export of a Git tree", and "each deployment is served from its own
  copy of the source"
  ([Artifact Storage](https://doco.cd/latest/Reference/Artifact-Storage/)).
  Git can never delete live data, because nothing it manages holds live data.
- **The catch.** Data written through "bind mounts with relative paths" in the
  artifact storage "will be lost" when the service is redeployed from a new
  revision. Use named volumes or absolute host paths
  ([Getting Started](https://doco.cd/latest/Getting-Started/)). The three
  relative binds in `cloud/` would have to move first; `${APPDATA_DIR}` ones
  are fine.
- **`.env`.** `env_files` defaults to `.env` relative to `working_dir`, ignored if
  missing. An absolute path is "read as given from the doco-cd container
  filesystem", so a host `.env` can be mounted in
  ([Deploy Settings](https://doco.cd/latest/Deploy-Settings/)).
- **Secrets.** SOPS-encrypted files in the repo
  ([Encryption](https://doco.cd/latest/Advanced/Encryption/)), or external
  providers referenced under `external_secrets`, including a
  [Bitwarden vault](https://doco.cd/latest/External-Secrets/Bitwarden-Vault-Vaultwarden/)
  via a REST sidecar that needs a Bitwarden personal API key **and the master
  password** in its env, and Bitwarden Secrets Manager.
- **Rollback.** No rollback command. Deploy an older ref by setting
  `reference` to a tag or SHA; retained artifacts make that fast. Failed deploys
  retry with a budget; "a retry of a failed deploy stage recreates the whole
  stack" ([Core Concepts](https://doco.cd/latest/Core-Concepts/)).
- **Cleanup defaults.** `remove_orphans: true` and `prune_images: true` by
  default; `destroy` is opt-in and only touches stacks it deployed.
- **Multi-host.** One instance targeting several hosts through Docker contexts
  over SSH or TLS; bind paths "must exist on the remote host"
  ([Docker Contexts](https://doco.cd/latest/Advanced/Docker-Contexts/)). Or one
  instance per host.
- **Hooks.** No shell inside the container, so no pre/post-deploy scripts there
  ([Known Limitations](https://doco.cd/latest/Known-Limitations/)). A
  "Pi-hole answers before stopping" check would have to live outside it (sync
  windows and init containers are the documented substitutes).
- **Project names.** `name` must be unique per host and "renaming a deployed
  project is not possible", so it must match the existing project names to
  adopt the running stacks (*adoption itself unverified*).
- **Unraid fit.** Plain container; data dir must be on the array or a pool.
- **Upkeep.** Low: one container per host (or one total), config in git. Fast
  release cadence means frequent updates.

## 7. Dockhand

`Finsys/dockhand`, v1.0.60 (2026-11-28), about 7.3k stars, first commit
2025-12. A self-hosted Docker management UI that covers the same ground as
Portainer. Sources: the [user manual](https://dockhand.pro/manual/) (one long
page; anchors cited below), the [repo](https://github.com/Finsys/dockhand) and its
source, and the [LICENSE](https://github.com/Finsys/dockhand/blob/main/LICENSE.md).

- **Shape.** One container with the Docker socket. It uses SQLite by default
  (Postgres optional through `DATABASE_URL`). The manual asks for 512 MB RAM
  minimum and 1 GB recommended, and says "Do not expose Dockhand to the public
  internet" ([manual: system requirements, deployment examples](https://dockhand.pro/manual/#system-requirements)).
- **Working tree (git stacks).** Repos are cloned into `git-repos/` under
  Dockhand's data dir. Every sync **deletes the clone and clones again**
  ("Always re-clone to ensure clean state"), then copies the compose file's folder
  (or a configured context dir) into the stack directory and deploys from there
  ([src/lib/server/git.ts](https://github.com/Finsys/dockhand/blob/main/src/lib/server/git.ts)).
  The stack directory is `$DATA_DIR/stacks/<env>/<stack>`, or
  `STACKS_DIR/<stack>` when `STACKS_DIR` is set
  ([manual: custom stacks directory](https://dockhand.pro/manual/#stacks-dir)). Git
  never runs in a directory that holds data.
- **Untracked / in-tree data.** Removing a file in git deletes it from the stack
  directory "ONLY when the manifest of files Dockhand wrote on the previous sync
  lists it, the new clone no longer contains it, AND the bytes on disk still match
  what Dockhand wrote". "User-created files (volume data) → never in the manifest
  → untouchable", and `.env`/compose files are never auto-deleted
  ([src/lib/server/git-deletions.ts](https://github.com/Finsys/dockhand/blob/main/src/lib/server/git-deletions.ts)).
  This is the closest any tool here comes to a guard against #15. A tracked file
  edited on the server is not deleted, but the copy step overwrites it on the
  next sync (*inferred from the copy code, not stated in the docs*).
- **Relative bind mounts.** They resolve against the stack directory, so
  `./nextcloud/config` would mean `<stack dir>/cloud/nextcloud/config`, a **new
  location**, and the existing data would have to be moved there. Data written
  there survives syncs (see above). Because the daemon resolves paths on the
  host, the manual says the "simplest and most reliable approach" is to mount
  the data dir at the same path inside and outside the container
  ([manual: data storage](https://dockhand.pro/manual/#data-storage)).
  `${APPDATA_DIR}` binds work unchanged.
- **Adopting what runs today.** "Stacks > Import" adopts running compose
  projects in place: "their compose and .env files remain in their original
  location - they are **not copied**" ([manual: adopting untracked stacks](https://dockhand.pro/manual/#stacks-import)).
  Directories outside the data dir need `EXTRA_STACK_ROOTS`. So Dockhand could
  manage the current live checkout with no git involved, as Komodo's
  "files on host" can. Converting an adopted stack to a git stack copies the
  on-disk `.env` values into Dockhand's database as **non-secret** variables,
  unless they are marked secret in the editor
  ([src/lib/server/stack-attach-core.ts](https://github.com/Finsys/dockhand/blob/main/src/lib/server/stack-attach-core.ts)).
- **Triggers.** A cron-scheduled auto-sync, or a webhook that redeploys "if there
  are new commits since the last sync". A sync redeploys only when files under the
  compose file's folder changed ([manual: git stacks, webhooks](https://dockhand.pro/manual/#stacks-git);
  `git.ts`). A GitHub webhook needs Dockhand reachable from the internet, which
  the manual advises against, so here it would be polling.
- **Rollback.** No rollback command and no commit pin. The git stack follows a
  branch; the per-stack "Branch" field is an override. It is passed to
  `git clone --branch`, which also accepts a tag (*not documented as a feature*).
  "Every deploy is recorded" in a Deploys tab, including failures before compose
  ran. Restoring a backup brings back files and data, but images are pulled again
  by tag (so `:latest` can come back newer), and "restoring a git stack restores
  files, not the git binding" ([manual: backups](https://dockhand.pro/manual/#backups-restore)).
  The restic-based backups are in beta behind `FEAT_BACKUPS_ENABLED=true`.
- **Multi-host.** Each remote host runs the **Hawser** agent
  ([`Finsys/hawser`](https://github.com/Finsys/hawser), MIT). In standard mode
  "Dockhand connects directly to the Hawser agent"; in edge mode it "initiates an
  outbound WebSocket connection to Dockhand" ([manual: Hawser modes](https://dockhand.pro/manual/#hawser-modes)).
  "Source of truth: Compose files live on the Dockhand node", and Hawser writes
  the files relative binds need onto the remote host. The Pi would therefore run
  only the agent, and redeploying the Pi would depend on the host that runs
  Dockhand being up.
- **Secrets.** Stack variables live in Dockhand's database, with a secret flag
  (stored encrypted; see [manual: encryption](https://dockhand.pro/manual/#encryption)).
  External providers: 1Password, Vault, Infisical, Doppler, Bitwarden, Proton,
  KeePass, Azure Key Vault, Psono, and SOPS (age)
  ([manual: secrets providers](https://dockhand.pro/manual/#secrets-providers)).
  The **Bitwarden provider is Bitwarden Secrets Manager** through the official
  `bws` CLI and a machine-account token, not a personal vault
  ([src/lib/server/secretproviders/bitwarden.ts](https://github.com/Finsys/dockhand/blob/main/src/lib/server/secretproviders/bitwarden.ts)).
  With SOPS, "the secrets live in the stack's own env file, and the provider only
  holds the age key that opens them"; values are injected through the
  environment, not written to disk. Secrets are "re-resolved on deploy, start,
  recreate, and service update", not on a plain restart.
- **Unraid fit.** Plain container. Unraid Community Apps lists templates, which
  are community-made, not first-party
  ([CA listing](https://ca.unraid.net/apps/dockhand-0bvxbg60wkik0a),
  [forum thread](https://forums.unraid.net/topic/196169-dockhand-docker-management-tool/)).
  The manual doesn't mention Unraid. The data dir (and `STACKS_DIR`) must sit on
  the array or a pool, mounted at the same path inside the container.
- **Licensing.** Source-available under **BSL 1.1**, not open source. Each version
  becomes Apache 2.0 four years after release. Production use is free for
  "individuals for personal use (home labs, hobby projects)". A paid
  Commercial License (SMB $499/host/year, Enterprise $1,499/host/year, per
  [dockhand.pro](https://dockhand.pro/)) is required for production use by
  businesses and other organisations. The free edition includes git stacks,
  unlimited environments, scanning, OIDC/SSO and MFA. Paid adds a commercial
  licence and support; Enterprise adds LDAP/AD, RBAC and audit logging,
  gated by a license key. No telemetry; the key is validated locally
  ([LICENSE.md](https://github.com/Finsys/dockhand/blob/main/LICENSE.md)).
- **Maturity and maintainers.** About a year old and released very often
  (v1.0.58 to v1.0.60 within twelve days), with around 400 open issues. The
  licensor is one person (Finsys, Jaroslaw Krochmalski). The top committer has
  734 commits and the next has 11, so the project effectively rests on one
  developer. Its schema migrations and `scripts/emergency/` (relocating stack
  paths, exporting stacks) show the storage layout has changed before.

### Dockhand head-to-head

| | Dockhand | Portainer CE | Compose Manager Plus |
|---|---|---|---|
| Git deploy, data safety | Re-clones each time into a separate clone; copies into a stack dir; deletion is limited to files it wrote and nobody changed | Clones into its data volume; docs don't describe deletion behaviour | Persistent clone per stack; never deletes untracked files; refuses an overwrite |
| Relative binds | Supported (resolve in the stack dir) | **Business Edition only** | Resolve inside the clone |
| Pre-deploy checks | A Validate action exists ([manual](https://dockhand.pro/manual/#stacks-validate)); not researched | None documented | `compose config`, `.env.example` keys, port/name clashes, dry run |
| Rollback | No commit pin; deploy history | No git rollback documented | `--commit <id>`, and the old commit is restored if a pre-`up` check fails |
| Multi-host | Hawser agent (MIT), edge mode | Agent / Edge Agent | Unraid only |
| Secrets | DB vars, SOPS, 10 providers incl. Bitwarden Secrets Manager | DB vars, `stack.env` | `.env` on disk |
| Existing stacks | Adopt in place | Not adoptable as git stacks (*unverified*) | Convert in place, keeping project name and `.env` |
| Licence | BSL 1.1, free for home labs | Zlib (open source) | Not declared on GitHub |
| Bus factor | One main developer | Company-backed | One main maintainer |

**What Dockhand adds over Portainer CE here:** relative binds without paying,
the deletion manifest (a direct answer to #15), adopting running stacks in place,
SOPS and more secret providers, and an outbound-only agent. **What it doesn't add
over Compose Manager Plus on Unraid:** pre-deploy checks, commit-level rollback
with automatic revert, and running as a native plugin. Its gain over CMP is
one tool for both hosts. Like Portainer, it is a UI holding state in its own
database, and it would become the controller for the stack it runs in, unless it
sits outside `network-services`.

## 8. Others looked at briefly

- **Arcane** (`getarcaneapp/arcane`, v3.2.0, about 10.7k stars): a Docker
  management UI with a GitOps sync feature that stages files from a temporary
  clone into its projects directory
  ([sync service source](https://github.com/getarcaneapp/arcane/blob/main/backend/internal/gitops/children/sync/service.go)).
  Not researched in depth; closest in spirit to Portainer.
- **Dockge**: no git deploy (requested in
  [discussion #36](https://github.com/louislam/dockge/discussions/36)).
- **CI pushing to the hosts** (GitHub Actions deploying over SSH, or a self-hosted
  runner) is ruled out by #26's constraints: the repo is public, and a self-hosted
  runner would run fork PR code on a production host. Every option above is
  **pull-based**: the host fetches from GitHub, and GitHub needs no way in.

---

## Rollback: what no mechanism gives you

- **Images.** With `:latest` tags and Watchtower, the image is not in git, so
  deploying an old commit brings back old config with today's image. Pinned tags
  (with Renovate opening PRs for bumps, as Komodo's and Doco-CD's docs suggest)
  put the image version in git too.
- **Data.** An app that migrated its database on upgrade won't run on its old
  version again. Rolling back data means restoring from the Time Capsule
  backup or an app-level backup, outside any deploy tool.
- **App-editable config** (HA UI files, `*arr` settings) changes at runtime;
  a git rollback doesn't touch it unless it's tracked.

## What CI/CD would and wouldn't add

In plain terms:

- **CI (continuous integration)** = a robot that runs checks on every pull request
  on GitHub's machines, and reports pass or fail before you merge. #26 designs
  these checks (secret scan, allow-list guard, `.env.example` hygiene,
  `docker compose config`).
- **CD (continuous delivery/deployment)** = once `main` changes, the change reaches
  the servers without you running commands. In this repo, CD can only be
  **pull-based** (options 3–6, or a scripted option 1/2): the server asks GitHub
  "anything new?" and deploys it.

What it **would** add for one maintainer:

- Mistakes caught *before* they reach production: a leaked key, a typo'd YAML
  file, an unset variable. You are the only reviewer, so a second pair of
  (automated) eyes is the main gain.
- Repeatability: the same steps, in the same order, every time; no forgotten
  pre-pull check, no forgotten Pi.
- A record: each deploy tied to a commit, with a log of what ran.
- Scheduling: deploys at night, when nobody's watching Plex.

What it **wouldn't** add:

- **Proof the change works.** CI can't reach the LAN, the stacks or real data
  (#26). A green check means "valid and secret-free", not "Home Assistant still
  talks to the cameras".
- **Safer data.** It doesn't move service data out of the tree, back it up, or
  undo database migrations.
- **Less to learn at first.** A deploy tool is more software to update, back up,
  and debug when it misbehaves at 3 a.m. For one person and two hosts, the gain
  is mostly consistency, not speed.
- **A substitute for staging.** Testing network changes with real traffic still
  needs a canary or a staging copy (separate #19 questions).

## Open questions for the decision ticket

- Move service data (including the three relative binds in `cloud/`) out of the
  working tree first? Options 3, 5 (CE), 6 and 7 effectively require it for those
  binds (7 at least moves them); options 1, 2 and 4 are safer with it.
- One mechanism for both hosts (Komodo, Doco-CD, Portainer, Dockhand), or the Unraid plugin
  on Unraid plus something lighter (script or Doco-CD) on the Pi?
- Is a controller UI wanted, or is a config file plus CLI enough?
- Where do secrets live: `.env` on disk (backed up), SOPS in the repo, or
  Bitwarden fetched at deploy time (which puts a Bitwarden credential on each
  host)?
- Keep Watchtower (archived) and `:latest`, or pin image tags so rollback covers
  images?
- How does the Pi-hole rule get enforced: by the tool's ordering/windows, or by a
  script wrapped around it?
