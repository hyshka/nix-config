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

## Key decisions

- Keep OCI workloads plain Terranix; instance name stays `<name>` so Caddy DNS
  names do not change; use the project `default` profile; volumes stay plain.
- Pin image tags and digests; Renovate bumps them; no `latest`. A digest bump
  replaces the instance because E3 ignore-after-create is not built; volumes
  survive.
- New volumes are `security.shifted = "true"` and carry
  `lifecycle.prevent_destroy = true`. Shifted volumes store raw container ids
  on disk: guest root is host uid `0`, and an app uid keeps its numeric id.
- Bindery uses `oci.uid`/`oci.gid`, `initial.*`, `raw.idmap`, and
  `BINDERY_DIR_MODE=inherit` with a host default ACL instead of an entrypoint;
  its app database state re-pointed at `*.incus` names.
- SilverBullet mounts `/data` instead of `/space`, copies the image entrypoint
  in `oci.entrypoint`, turns nesting off, and relies on `boot.autorestart`.
- Decluttarr compares the config volume file block by `source_path`, not bytes;
  do not edit the volume copy expecting a plan diff.
- Each secret-bearing workload has its own age identity and ciphertext; no
  nesting on an OCI secret volume; operator writes rotation; CI holds no sops
  key.
- There is no blackbox probe or alert for `silverbullet` or `decluttarr` yet;
  this is a recorded gap in `end-state.md`.

## Secrets

Settled by [E10](end-state.md#oci-secret-volumes): OCI is secret-free by
default. A workload that needs secrets uses guest-decrypt with its own age key
on its volume and ciphertext in `infra/<name>/secrets/`. CI never decrypts.

- Per-project, per-host tools volume `oci-tools-sops` (`tiny1`/`lab-default`)
  is shifted, guarded, and carries static `pkgsStatic.sops` at `/sops`.
- The workload entrypoint runs `/tools/sops exec-env` or `exec-file`; the
  secret volume is mounted read-only and nesting stays off.
- The operator rotates: edit repo ciphertext, push it to the workload volume
  with `--uid 0 --gid 0` and mode `0400`/`0640`, then restart the instance.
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

Not migrated yet; each needs one decision.

- **immich-kiosk** (`infra/immich-kiosk/`) — upstream image; convert module
  settings to config file/env vars (`networking.firewall` drops because Caddy
  fronts it); secret: one read-only scoped Immich API key.
- **homepage** (`infra/homepage/`) — upstream image with YAML config volume;
  keep `HOMEPAGE_VAR_*` widget keys server-side, not in git YAML; optional
  simplification: drop keyed widgets (Grafana, Immich, Jellyfin, *arr) and keep
  `siteMonitor` links to make it secret-free.
- **ntfy** (`infra/ntfy/`) — upstream image with `server.yml` volume plus cache
  volume; secret: auth user file and tokens (env file is the whole auth
  database today).
- **pinchflat** (`infra/pinchflat/`) — upstream image with `/config` volume;
  bind `/mnt/storage/mediacenter/media/youtube` at `/downloads`; needs gid
  `13000` write and group-writable files, same default ACL + `inherit` dir mode
  as bindery; secret: one env file.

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
