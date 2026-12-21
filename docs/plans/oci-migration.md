# OCI workload migration

Move workloads that need no NixOS system configuration to OCI application
containers. An OCI instance pulls an upstream image and gets no init, no
sops-nix, no `nix`, and no kernel or hardware ownership. Move a workload only
when it is one upstream image, its config is env vars or an app-owned file, its
state fits in one volume, it owns no network interface/sysctl/device, and its
secrets can be delivered as a file or env var.

`infra/byparr/default.nix` is the minimal example. OCI workloads are plain
Terranix `resource.incus_instance` blocks, not NixOS images.

## Moved containers

- **bindery** (`infra/bindery/`) — `oci-github:vavallee/bindery:v1.4.2@sha256:e47b2024...`;
  `bindery-config` (`/config`) plus host bind `/mnt/storage/mediacenter` at
  `/data`; process ids from `oci.uid`/`oci.gid`, volume root from
  `initial.uid`/`gid`/`mode`, `raw.idmap`, inherited dir mode with host
  default ACL; host networking and loopback relaxed were removed; old podman
  unit/user/tmpfiles/persistence/firewall entry removed from `media-arr`; Caddy
  uses `bindery.incus`.
- **silverbullet** (`infra/silverbullet/`) — pinned 2.11.0 digest; existing
  `silverbullet_data` at `/data`, `silverbullet-persist` at `/persist` ro,
  `oci-tools-sops` at `/tools` ro; `oci.entrypoint` runs
  `/tools/sops exec-env ... /sbin/tini -- /docker-entrypoint.sh`;
  `SOPS_AGE_KEY_FILE=/persist/etc/sops/age.key`; `boot.autorestart`; no nesting
  or host port; `configuration.nix` removed; `secrets/silverbullet.yaml` kept
  as rotation ciphertext source; restic path removed; Caddy unchanged.
- **decluttarr** (`infra/decluttarr/`) — pinned v2.2.0 digest;
  `decluttarr-config` at `/app/config` with the YAML file block and
  `decluttarr-persist` at `/persist` ro; `oci.entrypoint` runs
  `/tools/sops exec-env ... python main.py`; `TZ=America/Edmonton`; config URLs
  use `media-arr.incus` and `media-download.incus`; own age recipient and flat
  sops env file; old `decluttarr-config` oneshot, `podman-decluttarr` unit,
  `decluttarr_env` secret, and stale state removed from `media-arr`.
- **homepage** (`infra/homepage/`) — pinned v2.10.0 digest;
  `homepage-config` at `/app/config` with tracked YAML (`settings.yaml`,
  `bookmarks.yaml`, `services.yaml`, `widgets.yaml`, empty `docker.yaml`,
  `kubernetes.yaml`, `proxmox.yaml`) and empty `custom.css`/`custom.js`;
  `homepage-persist` at `/persist` ro and `oci-tools-sops` at `/tools` ro;
  `PORT=8082`, `HOMEPAGE_ALLOWED_HOSTS=dashboard.home.hyshka.com`, and
  `LOG_TARGETS=stdout`; `oci.entrypoint` runs
  `/tools/sops exec-env /persist/etc/sops/homepage.yaml` around
  `docker-entrypoint.sh node server.js`; `HOMEPAGE_VAR_*` placeholders stay in
  the git YAML keyed widgets and values live in flat sops env ciphertext;
  `configuration.nix` removed; Caddy route unchanged.
- **immich-kiosk** (`infra/immich-kiosk/`) — pinned 0.48.1 digest;
  `oci.uid`/`oci.gid` `65532` (distroless nonroot); `immich-kiosk-config` at
  `/config` with `/config.yaml` from git via `writeText` and `source_path`;
  `immich-kiosk-persist` at `/persist` ro and `oci-tools-sops` at `/tools` ro
  plus `/usr/bin` ro (the image symlinks `/bin -> usr/bin`; the tools volume's
  static busybox `/sh` supplies the `/bin/sh` that `sops exec-env` needs);
  `oci.entrypoint` runs
  `/tools/sops exec-env /persist/etc/sops/immich-kiosk.yaml /kiosk`;
  `SOPS_AGE_KEY_FILE`; `KIOSK_IMMICH_API_KEY` in the sops env ciphertext; the
  age key and ciphertext are pushed as `65532:65532` mode `0400`; `TZ=America/Edmonton`;
  `boot.autorestart`; no nesting or host port; `configuration.nix` removed;
  Caddy unchanged.
- **ntfy** (`infra/ntfy/`) — `oci-docker:binwiederhier/ntfy:v2.38.4`
  digest; tracked `server.yml` on `ntfy-config` at `/etc/ntfy` with base URL,
  proxy, listeners, metrics, `/var/cache/ntfy` cache/auth/attachments, and
  `deny-all`; `ntfy-cache` at `/var/cache/ntfy` with existing
  `var/lib/private/ntfy-sh` cache/auth/attachments from `ntfy-persist` moved
  to its root once during cutover; `ntfy-persist` at `/persist` for the age
  key and ciphertext, and `oci-tools-sops` at `/tools` ro; `oci.entrypoint` runs
  `/tools/sops exec-env /persist/etc/sops/ntfy.yaml "ntfy serve"`;
  `SOPS_AGE_KEY_FILE`; auth users and tokens stay in flat sops env ciphertext;
  `boot.autorestart`; proxy and Caddy route unchanged; `configuration.nix`
  and its firewall removed.
- **pinchflat** (`infra/pinchflat/`) — digest-pinned upstream release
  (`latest@sha256:01b4f98a...`, the release's only published tag);
  non-secret settings as declared `environment.*` vars on the instance;
  `pinchflat-config` at `/config` with `initial.uid`/`gid`/`mode`
  `998`/`13000`/`0750` and existing `/var/lib/pinchflat` state moved to the
  volume root once; `pinchflat-persist` at `/persist` ro and `oci-tools-sops`
  at `/tools` ro; `oci.entrypoint` runs
  `/tools/sops exec-env /persist/etc/sops/pinchflat.yaml /app/bin/docker_start`;
  `oci.uid`/`gid` `998`/`13000`, `raw.idmap` gid `13000`; `UMASK=0002`,
  `ENABLE_PROMETHEUS=true`, and the YouTube bind gets the host default ACL;
  `configuration.nix` removed; Caddy unchanged.

## Key decisions

- Keep OCI workloads plain Terranix; instance name stays `<name>` so Caddy DNS
  names do not change; use the project `default` profile; volumes stay plain.
- Pin image tags and digests; Renovate bumps them; no mutable tag (a
  digest-pinned `latest` is the exception when upstream only publishes that
  tag, as with pinchflat). A digest bump replaces the instance through tofu:
  `incus_instance.image` requires replacement and E3 ignore-after-create is
  not built. Volumes survive; accept the destroy/create downtime as the current
  OCI exception.
- `incus rebuild` accepts an OCI digest source directly (tested on `tiny1` with
  Incus 7.6 client and 7.7 server). The command is
  `incus rebuild 'oci-github:<repo>:<tag>@sha256:<digest>' <instance>`, with the
  instance stopped and no snapshots; it changed the scratch image and kept the
  config. Import-then-rebuild is not needed. Use it for OCI digest bumps once E3
  ignore-after-create exists; today every existing OCI workload still takes the
  tofu replacement path.
- New volumes are `security.shifted = "true"` and carry
  `lifecycle.prevent_destroy = true`. Shifted volumes store raw container ids
  on disk: guest root is host uid `0`, and an app uid keeps its numeric id.
- Bindery uses `oci.uid`/`oci.gid`, `initial.*`, `raw.idmap`, and
  `BINDERY_DIR_MODE=inherit` with a host default ACL instead of an entrypoint;
  its app database state re-pointed at `*.incus` names.
- SilverBullet mounts `/data` instead of `/space`, copies the image entrypoint
  in `oci.entrypoint`, turns nesting off, and relies on `boot.autorestart`.
- Declared config files use the store-path volume pattern below; runtime state
  stays on a separate volume.
- Each secret-bearing workload has its own age identity and ciphertext; no
  nesting on an OCI secret volume; operator writes rotation; CI holds no sops
  key.
- There is no blackbox probe or alert for `silverbullet`, `decluttarr`, or
  `homepage` yet; this is a recorded gap in `end-state.md`.

## Declared config

Non-secret config is tracked in git under `infra/<name>/` and rendered into the
Nix store with `writeText`. A `<name>-config` volume carries each file with a
`file` block whose `source_path` is the store path. A changed file produces a
new store path, so OpenTofu plans a re-upload; provider 1.2.1 deletes and
re-uploads the volume file. Never put file bytes in `file.content`; the `file`
block must use `source_path` only. Change detection compares the path string,
not bytes, so editing the volume copy in place is not a plan diff.

A config-only change updates the volume file but does not replace the
instance; restart the instance so the app rereads it. Runtime state, caches,
databases, and anything the app writes live on `<name>-persist`, never on
`<name>-config`.

Where a workload has no runtime state, its existing `<name>-persist` volume
remains the read-only secret volume, as with `decluttarr`. Where it has runtime
state on `<name>-persist`, give secrets their own read-only `<name>-secrets`
volume for the age key and ciphertext. In both cases the secret volume is
mounted at `/persist`, so `/persist/etc/sops/age.key` and the ciphertext path
stay uniform.

## Secrets

Settled by [E10](end-state.md#oci-secret-volumes): OCI is secret-free by
default. A workload that needs secrets uses guest-decrypt with its own age key
on its volume and ciphertext in `infra/<name>/secrets/`. CI never decrypts.

- Per-project, per-host tools volume `oci-tools-sops` (`tiny1`/`lab-default`)
  is shifted, guarded, and carries static `pkgsStatic.sops` at `/sops` and
  static busybox at `/sh`.
- The workload entrypoint runs `/tools/sops exec-env` or `exec-file`; the
  secret volume is mounted read-only and nesting stays off. `sops` runs its
  command through `/bin/sh -c`; a distroless image mounts the tools volume at
  `/usr/bin` when `/bin` symlinks there.
- The operator rotates: edit repo ciphertext, push it to the workload volume
  with `--uid`/`--gid` matching the workload's `oci.uid`/`oci.gid` and mode
  `0400`/`0640`, then restart the instance.
  Volume-only push paths are relative to the volume root
  (`/etc/sops/...`); the guest sees `/persist/etc/sops/...`.
- Provider constraints: use `file.source_path` only, never `content` in state;
  change detection compares the path string, not file bytes; provider 1.2.1
  deletes and re-uploads a volume file when `source_path`, mode, uid, or gid
  changes; instance `environment.*` and `config` are recorded in state and must
  not carry secret values.
- Rejected: secret values in `environment.*`, CI decryption, and a secret
  manager.

## Candidates

Not migrated yet. Each is one issue: a pinned upstream image, declared config
from git on `<name>-config`, runtime state on `<name>-persist`, secrets
through guest-decrypt, and removal of the NixOS workload.

Shared follow-ups:

- Add a blackbox/lifecycle probe and alert for OCI secret-bearing workloads;
  today a decrypt or startup failure is visible only through Incus/Caddy logs.

## Not candidates

Keep these as NixOS containers. Each fails the criteria for a specific reason.

| Workload | Blocker |
| --- | --- |
| `media-download` | WireGuard netdev, `rp_filter`, resolv kill-switch, routable-wait units |
| `calibre` | `calibre-watch` path unit running `calibredb`, fonts, userdb secret |
| `paperless` | OIDC secret injected in `ExecStart`, exporter, migration runbook, test-skip overlay |
| `forgejo` | `preStart` reconciling the OIDC auth source, dump, mailer secrets |
| `samba` | `smbpasswd` provisioning unit, avahi publishing, uid/gid map |
| `immich` | Multi-service stack: server, ML, postgres, redis |
| `caddy` | Plugin build with a pinned hash, ACME state, env secret |
| `ai` | ROCm device, `rocmOverrideGfx`, `ollama-rocm` build |
| `openchamber` | Needs `nix` and a login shell for agent builds |
| `forgejo-docker-runner` | Virtual machine for podman nesting |

`jellyfin` also stays. The GPU device works in OCI, but the NixOS image is what
guarantees the VAAPI driver set.
