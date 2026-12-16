# OCI workload migration

> **Target, not current.** Sections A and B are not implemented. OCI workloads
> are plain Terranix. The OCI secret tools volume and the rotation writer are
> still unbuilt. See [Secrets](#secrets).

Move workloads that need no NixOS system configuration to OCI application
containers. An OCI instance pulls an upstream image and gets no init, no
sops-nix, no `nix`, and no kernel or hardware ownership. Only move a workload
when all of these hold:

- It runs as one upstream image.
- Configuration is env vars or a file the app owns.
- State fits in one volume.
- It owns no network interface, sysctl, or device driver.
- Its secrets can be delivered as a file or env var.

The payoff is fewer `nixosSystem` evals and squashfs builds per apply. Updates
become image tag bumps via Renovate.

`infra/byparr/default.nix` is the working example: a hand-written
`incus_instance` with `image = "oci-github:..."`.

## Shared prerequisites

- [x] Keep OCI workloads as plain Terranix resources. The NixOS workload option
  stays NixOS-only. An OCI workload is a hand-written
  `resource.incus_instance` with `image = "oci-github:..."`, as `byparr` does.
  OCI instances use the project `default` profile only, which is eth0 plus root
  disk. Volumes stay plain Terranix.
- [x] Settle secret delivery. [E10](end-state.md#oci-secret-volumes) chooses
  guest-decrypt with the workload's own key. OCI is secret-free by default and
  CI never decrypts. The shared sops tools volume and the rotation writer are
  still unbuilt, so secret-bearing moves stay blocked on that implementation.
- [x] Keep the `<name>.incus` DNS name per workload. The instance name stays
  `<name>`, so Caddy upstreams in `infra/caddy/configuration.nix` keep working
  unchanged.
- [x] Pin image tags explicitly and let Renovate bump them. The regex manager in
  `renovate.json` also reads and writes digests. No `latest`.

## A. Lift out of NixOS first

These already run an OCI image inside a NixOS container. The NixOS image only
adds podman, so removing it is mechanical.

- [ ] **silverbullet** (`infra/silverbullet/`)
  - [ ] Drop `nixosImages.silverbullet`.
  - [ ] Instance uses the `silverbulletmd/silverbullet` image already pinned in
    the config, with `silverbullet_data` mounted at `/space`.
  - [ ] Port the sops env file to the agreed secret channel.
  - [ ] Delete `networking.firewall` and the `virtualisation.oci-containers`
    block. Both become unnecessary.
- [ ] **bindery** (currently nested in `infra/media-arr/`)
  - [ ] Move to `infra/bindery/`, image `ghcr.io/vavallee/bindery`.
  - [ ] Volume for `/config`, bind `/mnt/storage/mediacenter` at `/data`.
  - [ ] Set the service uid to `999` and the shared gid to `13000` through a
    disk device plus `raw.idmap`. `user = "999:13000"` and `--umask=0002` are
    podman options with no Incus equivalent. Verify the image honours a umask
    env var. Otherwise files land group-unreadable.
  - [ ] `BINDERY_DOWNLOAD_ALLOW_LOOPBACK` and the `localhost` Prowlarr URL
    become `prowlarr.incus`. Host networking is gone.
  - [ ] Remove the `podman-bindery` unit, the `bindery` user, the tmpfiles rule,
    and the `/var/lib/bindery` persistence entry from `media-arr`.
- [ ] **decluttarr** (currently nested in `infra/media-arr/`)
  - [ ] Move to `infra/decluttarr/`, image
    `ghcr.io/manimatter/decluttarr`.
  - [ ] Volume for `/app/config`. Copy `decluttarr.yaml` through the volume
    `file` block, which uploads only at volume create. Do not rely on it for
    later config edits.
  - [ ] Point the Radarr and Sonarr URLs in `decluttarr.yaml` at
    `media-arr.incus` instead of `localhost`.
  - [ ] Port the sops env file to the agreed secret channel.
  - [ ] Remove the `decluttarr-config` oneshot and the `podman-decluttarr` unit
    from `media-arr`.

## B. Worth moving, needs one decision each

- [ ] **immich-kiosk** (`infra/immich-kiosk/`)
  - [ ] Replace the NixOS module with the upstream image.
  - [ ] Convert the module settings to the app's config file or env vars. The
    only system-level item today is `networking.firewall`, which no longer
    applies because traffic comes from Caddy.
  - [ ] Secret: one Immich API key. Use a read-only scoped key.
- [ ] **homepage** (`infra/homepage/`)
  - [ ] Upstream image, config as YAML on a volume.
  - [ ] Secrets: `HOMEPAGE_VAR_*` widget keys. The dashboard is reachable on the
    LAN without auth, so these must stay server-side. Do not fold them into the
    YAML that ships in git.
  - [ ] Optional simplification: drop the widgets that need keys, which are
    Grafana, Immich, Jellyfin, and the \*arr suite. Keep `siteMonitor` links,
    which makes the workload genuinely secret-free.
- [ ] **ntfy** (`infra/ntfy/`)
  - [ ] Upstream image, `server.yml` on a volume plus the cache volume.
  - [ ] Secrets: auth user file and tokens. The env file today is the whole
    auth database, so this one is only as good as the secret channel.
- [ ] **pinchflat** (`infra/pinchflat/`)
  - [ ] Upstream image, volume for `/config`, bind
    `/mnt/storage/mediacenter/media/youtube` at `/downloads`.
  - [ ] Needs gid `13000` write access plus `umask 0002`. Same idmap friction as
    bindery.
  - [ ] Secret: one env file.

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
| `forgejo-build-runner` | Virtual machine for podman nesting |

`jellyfin` also stays. The GPU device works in OCI, but the NixOS image is what
guarantees the VAAPI driver set.

## Secrets

Settled by [E10](end-state.md#oci-secret-volumes): OCI is secret-free by
default. A workload that needs secrets uses guest-decrypt with its own key. CI
never decrypts. The tools volume and rotation writer remain unbuilt.

Provider constraints that shape the migration, verified against `lxc/incus`
1.2.1:

- `incus_instance.file` and `incus_storage_volume.file` accept `source_path` or
  `content`. `content` lands in state verbatim. Use `source_path` only.
- `source_path` stores the path, not the bytes.
- Change detection compares the `source_path` string, not the file contents. If
  the file changes at the same path, nothing re-uploads. Bump the filename with
  a content hash suffix to force it.
- `incus_storage_volume.file` uploads only at volume create, never on update.
- `incus_instance.exec.environment` and `config` are recorded in state.

Rejected: `environment.*` in instance config, CI decryption, and a secret
manager. E10 records why.
