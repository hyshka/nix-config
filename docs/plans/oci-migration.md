# OCI workload migration

> **Target, not current.** Section A is partly built. `bindery` is defined as
> an OCI instance, not yet applied, and the per-project secret tools volume is
> in `infra/oci-tools/`. `decluttarr` and `silverbullet` still run in NixOS
> until an operator pushes their keys and ciphertext. See [Secrets](#secrets).
> Section B is not implemented. OCI workloads are plain Terranix.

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
  CI never decrypts. The per-project sops tools volume is in
  `infra/oci-tools/`. Secret-bearing moves wait on the operator cutover.
- [x] Keep the `<name>.incus` DNS name per workload. The instance name stays
  `<name>`, so Caddy upstreams in `infra/caddy/configuration.nix` keep working
  unchanged.
- [x] Pin image tags explicitly and let Renovate bump them. The regex manager in
  `renovate.json` also reads and writes digests. No `latest`.

## A. Lift out of NixOS first

These already run an OCI image inside a NixOS container. The NixOS image only
adds podman, so removing it is mechanical.

- [ ] **silverbullet** (`infra/silverbullet/`) — first secret-bearing move.
  See [SilverBullet migration](#silverbullet-migration). It is not mechanical:
  the [E10](end-state.md#oci-secret-volumes) tools volume is built, but the
  operator still has to push the key and ciphertext.
- [x] **bindery** (was nested in `infra/media-arr/`) — moved to
  `infra/bindery/` as `oci-github:vavallee/bindery:v1.4.2@sha256:e47b2024...`;
  see [Bindery migration](#bindery-migration).
  - [x] Image `ghcr.io/vavallee/bindery`, tag and digest pinned.
  - [x] New `bindery-config` volume for `/config`;
    `/mnt/storage/mediacenter` stays bound at `/data`.
  - [x] Uid `999` and gid `13000` come from `oci.uid`/`oci.gid`, the volume
    root from `initial.uid`/`gid`/`mode`, and the mapping from `raw.idmap`.
    `BINDERY_DIR_MODE=inherit` with a host default ACL keeps new files `0664`
    and directories `2775` despite the fixed `022` umask.
  - [x] `BINDERY_DOWNLOAD_ALLOW_LOOPBACK` and host networking are gone. The
    Prowlarr and download-client URLs are bindery database state, not Nix, so
    the cutover re-points the Prowlarr connection at `media-arr.incus:9696` and
    the download clients at `media-download.incus:8080` and `:8085` in the UI.
  - [x] The `podman-bindery` unit, the `bindery` user, the tmpfiles rule, the
    `/var/lib/bindery` persistence entry, and the `8787` firewall entry are gone
    from `media-arr`; the Caddy upstream moved to `bindery.incus`.
- [ ] **decluttarr** (currently nested in `infra/media-arr/`)
  - [ ] Move to `infra/decluttarr/`, image
    `ghcr.io/manimatter/decluttarr`.
  - [ ] Volume for `/app/config`. Copy `decluttarr.yaml` through the volume
    `file` block. It compares the source path, not the bytes, so a same-path
    edit does not re-upload. Do not rely on it for later config edits.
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
  - [ ] Needs gid `13000` write access and group-writable files; use the same
    default ACL and `inherit` directory mode as bindery.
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
never decrypts. The per-project tools volume is built in `infra/oci-tools/`.
The rotation writer is the operator commands in the SilverBullet phase below.
No workload consumes the channel yet.

Provider constraints that shape the migration, verified against `lxc/incus`
1.2.1:

- `incus_instance.file` and `incus_storage_volume.file` accept `source_path` or
  `content`. `content` lands in state verbatim. Use `source_path` only.
- `source_path` stores the path, not the bytes.
- Change detection compares the `source_path` string, not the file contents. If
  the file changes at the same path, nothing re-uploads. Bump the filename with
  a content hash suffix to force it.
- `incus_storage_volume.file` re-uploads on update when `source_path`, mode,
  uid, or gid change (provider 1.2.1, `resource_storage_volume.go` `Update`).
  It still compares the path string, not the bytes.
- `incus_instance.exec.environment` and `config` are recorded in state.

Rejected: `environment.*` in instance config, CI decryption, and a secret
manager. E10 records why.

## SilverBullet migration

> **Target, not current.** Phase 1, the tools volume in `infra/oci-tools/`, is
> built. Nothing else below is built, and the workload still runs as a NixOS
> container with podman.

SilverBullet is the first secret-bearing OCI move. The NixOS image adds only
podman, a firewall port, and sops-nix; none of that survives the move. The move
is small. The secret channel is not: the app needs `SB_USER` for basic auth,
and [E10](end-state.md#oci-secret-volumes) is the only agreed way to deliver it.

**Do not build a silverbullet-only channel.** If the E10 minimum below is not
wanted now, leave silverbullet in NixOS and skip this plan. The payoff for one
workload does not justify the tooling on its own; the tooling is justified by
E10 and by the next secret-bearing OCI move (homepage, ntfy, pinchflat,
immich-kiosk).

The cost is front-loaded: a static sops build, a tools volume, an
idmap-dependent rotation, and a new failure mode, to remove one `nixosSystem`
eval and one image build. Land the tooling (phase 1) as its own change with its
own soak; if it stalls, silverbullet stays NixOS and loses only the cleanup.
"Keep NixOS" is a real option, not a failure.

### Decisions

- **Move it, and make it the first E10 consumer.** It is a leaf, one image, one
  volume, env-only config, and no network or device ownership.
- **Mount the space at `/data`, not `/space`.** The pinned 2.11.0 entrypoint
  prefers `/data` and deprecates `/space`; the volume content is the same.
- **Reproduce the image entrypoint in `oci.entrypoint`.** Incus replaces the
  image entrypoint and command with `oci.entrypoint`, so the argv carries
  `/sbin/tini -- /docker-entrypoint.sh` after the decryptor. The image's
  entrypoint is what resolves `PUID`/`PGID` and `SB_FOLDER`.
- **`boot.autorestart = "true"`.** The podman unit carried `Restart=on-failure`;
  Incus has no implicit supervision and leaves a stopped OCI container stopped.
  Auto-restart is capped at ten per minute.
- **No nesting.** E10 requires it off on an instance that mounts a secret
  volume. The old container needed nesting only for podman's procfs.
- **No host port and no route change.** Caddy already reaches
  `silverbullet.incus:3000`; DNS, the Caddy upstream, and the homepage entry
  stay as they are.
- **The operator writes rotation.** E10 leaves CI-or-operator open. One
  operator and a rare rotation do not justify a second writer; CI keeps holding
  no sops key.
- **A digest bump replaces the instance.** The end-state `ignore_changes` for
  OCI is not built. Replacement is the documented OCI exception and is
  acceptable for this leaf; volumes survive. The path is proven on `byparr`;
  silverbullet reuses it unchanged.

### Target

```nix
{
  resource.incus_instance.silverbullet = {
    name = "silverbullet";
    project = "lab-default";
    remote = "tiny1";
    image = "oci-github:silverbulletmd/silverbullet:2.11.0@sha256:<digest>";
    config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
    config."oci.entrypoint" =
      "/tools/sops exec-env /persist/etc/sops/silverbullet.yaml "
      + ''"/sbin/tini -- /docker-entrypoint.sh"'';
    config."boot.autorestart" = "true";
    depends_on = [
      "incus_storage_volume.silverbullet_data"
      "incus_storage_volume.silverbullet-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "data";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet_data";
          path = "/data";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet-persist";
          path = "/persist";
          readonly = "true";
        };
      }
      {
        name = "tools";
        type = "disk";
        properties = {
          pool = "default";
          source = "oci-tools-sops";
          path = "/tools";
          readonly = "true";
        };
      }
    ];
  };
}
```

The existing `silverbullet_data` and `silverbullet-persist` volumes, their
`security.shifted` flags, their guards, and the age key do not change. The
generated `nixosImages.silverbullet` instance, image, and `profiles` entry go
away; the hand-written resource sets name, project, remote, and image itself.
`type` is optional: provider 1.2.1 defaults it to `container`, so it is left
out.

Resolve `<digest>` in phase 0; the flip merge must carry the literal
`@sha256:...`, because the Renovate regex manager matches tags and digests, not
a placeholder.

`environment.SOPS_AGE_KEY_FILE` is an ordinary Incus instance option
(`environment.*`, live-update). Incus exports it to the container init, so the
entrypoint inherits it and needs no `/usr/bin/env`. Do not assume `env` exists
in an arbitrary image: Alpine, Debian, and Ubuntu ship it, but distroless and
scratch images do not, and the path varies. This image is Alpine and provides
`/bin/sh` and `tini`, which the entrypoint does need.

`oci.entrypoint` is split with shell quoting and sops runs its command through
`/bin/sh -c`, so the inner quotes are required: Incus passes each shell word as
one argv element, and sops takes the whole command as one argument. Nix's
`''...''` string avoids escaping the quotes. Verify `/sbin/tini` and
`/docker-entrypoint.sh` once against the pulled image.

### The E10 minimum

1. **Tools volume, one per (remote, project).** Incus volumes are scoped to a
   project on one remote, so E10's "host-level" tools volume is one volume per
   (remote, project). `tiny1`/`lab-default` has the first, `oci-tools-sops` in
   `infra/oci-tools/default.nix`. Resource addresses are global, so a second
   host needs its own address and name, for example `oci-tools-sops-starship`;
   E10's wording now says per project.
   - One volume, `oci-tools-sops`, with `remote = "tiny1"`,
     `lifecycle.prevent_destroy` like every other volume (E2). It holds no data
     and holds no secret, so a guard costs nothing; a replacement is an explicit
     change, not an accident.
   - One `file` block: `source_path = lib.getExe sops`, `target_path = "/sops"`,
     `mode = "0755"`, on a `security.shifted` volume. An unshifted custom volume
     is tied to the attaching container's idmap, and Incus refuses a second
     container whose idmap differs (bindery has `raw.idmap`; silverbullet does
     not). A shifted volume uses idmapped mounts, and mode `0755` still runs if
     the upload lands on an unmapped id.
   - `pkgsStatic.sops`, not `pkgs.sops`. `pkgs.sops` is dynamically linked to
     glibc (`ldd` shows `libc.so.6` and the `/nix/store/...-glibc-...` loader);
     the image is Alpine/musl and has no `/nix/store`, so it cannot execute it.
     `pkgsStatic.sops` is the musl build; it is not in the binary cache today,
     so the first build compiles it. Confirm `file` says "statically linked".
   - `pkgsStatic.sops` is a normal dependency of `config.tf.json` through
     `source_path`, so building the tofu config or running any tofu app builds
     it and the store path exists for direct `tofu apply` too. `plan`,
     `validate`, and `apply` all pay that build until publish owns artifacts
     (E8).
   - On a nixpkgs bump the store path changes; provider 1.2.1 deletes and
     re-uploads the file on update, so no versioned volume or manual replace is
     needed. The delete-and-upload window can briefly remove `/tools/sops` from
     a running instance; restart the instance after an apply that changes it.
2. **Ciphertext on the persist volume.** The age key already lives at
   `/persist/etc/sops/age.key`; put the workload's own `silverbullet.yaml` at
   `/persist/etc/sops/silverbullet.yaml`. It is the same ciphertext git holds
   and sops-nix decrypts on the host, so there is one file to rotate, not two.
   The operator pushes it; tofu does not declare it, so a rotation is not a
   plan.
3. **Rotation writer.** The operator, on the workstation. Commands name the
   remote explicitly; a bare `incus` command uses whatever remote is default.
   - edit and re-encrypt `infra/silverbullet/secrets/silverbullet.yaml`;

   - push the ciphertext into the volume and restart. The running process keeps
     the old environment until the restart, so the new password takes effect
     only then:

     ```bash
     incus storage volume file push --project lab-default \
       --uid 1000000 --gid 1000000 --mode 0640 \
       infra/silverbullet/secrets/silverbullet.yaml tiny1:default \
       silverbullet-persist/etc/sops/silverbullet.yaml
     incus restart --project lab-default tiny1:silverbullet
     ```

   - `--uid 1000000` is the fleet idmap base (the Incus module's
     `1000000:1000000000` root subuid/subgid window; `security.idmap.isolated`
     unset). The volume API writes the host uid raw, so 1000000 is guest root.
     Phase 0 reads the host owner of the key, which is a guest-root file; if it
     is not 1000000, use the value it reports, do not guess.
4. **Restore.** If the persist volume is restored from restic, re-push the
   current ciphertext from git before starting, and check ownership
   (`stat -c '%u %a'` on the volume root and on the key). A restored volume can
   carry the previous password and can lose the shifted owner; fix both before
   start. The key itself restores with the volume.

Read-only is intent, not a boundary; with nesting off the guest cannot remount
it. The key stays `0400` and is read by sops as guest root before the entrypoint
drops privileges.

### Secret shape

The OCI guest and the NixOS container read the same ciphertext,
`infra/silverbullet/secrets/silverbullet.yaml`, with one flat key per
environment variable that auth needs, today only `SB_USER`. Commit `9ae04de`
did the reshape: `sops.secrets.SB_USER` plus
`sops.templates."environmentFile"` renders the `KEY=value` line that the NixOS
container reads, and `sops exec-env` exports `SB_USER` in the guest. One file,
one rotation.

Keep the template line exact:

```nix
SB_USER=${config.sops.placeholder.SB_USER}
```

Podman's `--env-file` uses the key and value as-is, including whitespace and
quotes, so `SB_USER = "..."` creates a variable named `SB_USER` whose value
starts with a space and a quote. The app then never sees `SB_USER`, and
SilverBullet runs without auth.

A revert of the flip still boots: `configuration.nix` stays, and the revert
restores the `nixosImages` entry that builds it.

The `.sops.yaml` rule already covers `infra/silverbullet/secrets/*.yaml`, and
`scripts/check-sops.sh` keeps checking it.

### Phases

Phase 1 is in the tree; its live gate needs `tiny1`.

| Phase | Merge | Changes | Gate |
| --- | --- | --- | --- |
| 0 | none | preflight | digest pull, static sops, key and owner |
| 1 | tooling | `oci-tools-sops` volume | sops runs in the Alpine image |
| 2 | none | ciphertext push | the guest key decrypts the volume copy |
| 3 | flip | OCI instance; keep `configuration.nix` | auth and data intact |
| 4 | cleanup | old source and secret, docs, probe | one release later |

**Phase 0, preflight.** Prove the paths the plan depends on before changing
anything. Use explicit remotes.

```bash
# 1. The digest path is proven on byparr; do not repeat the drill. Record the
#    date and PR in the end-state gap list.

# 2. SilverBullet's digest and entrypoint.
skopeo inspect docker://ghcr.io/silverbulletmd/silverbullet:2.11.0 | jq -r .Digest
incus launch --ephemeral --project lab-default \
  oci-github:silverbulletmd/silverbullet:2.11.0@sha256:<digest> tiny1:sb-probe
incus exec --project lab-default tiny1:sb-probe -- \
  ls -l /sbin/tini /docker-entrypoint.sh
incus delete --force --project lab-default tiny1:sb-probe

# 3. A static decryptor. pkgs.sops is glibc-linked; this must be the musl build.
nix build --no-link --print-out-paths nixpkgs#pkgsStatic.sops
file "$(nix build --no-link --print-out-paths nixpkgs#pkgsStatic.sops)/bin/sops"

# 4. The identity and the data.
incus exec --project lab-default tiny1:silverbullet -- \
  stat -c '%u %g %a' /persist/etc/sops/age.key          # 0 0 400
incus exec --project lab-default tiny1:silverbullet -- \
  stat -c '%u %g' /var/lib/silverbullet                 # usually 0 0
incus exec --project lab-default tiny1:silverbullet -- \
  sh -c 'ls -A /var/lib/silverbullet | head'
stat -c '%u %a' \
  /var/lib/incus/storage-pools/default/custom/lab-default_silverbullet-persist/etc/sops/age.key
```

The last stat is the check that decides the rotation uid: guest root appears on
the host as the idmap base, so the key should be `1000000 400`. If it differs,
stop and fix the rotation command before using it. If the key is absent or not
`0 0 400` inside the guest, stop and run the end-state identity bootstrap. If
the digest pull fails, the host's Incus is older than OCI digest support. If the
CLI has no `oci-github` remote, add it once
(`incus remote add oci-github https://ghcr.io --protocol=oci`).

**Phase 1, tooling merge.** Add the `oci-tools-sops` volume with
`lifecycle.prevent_destroy` and its `pkgsStatic.sops` file block. No secret and
no instance change. After apply, prove the binary runs in this image:

```bash
incus launch --ephemeral --project lab-default \
  oci-github:silverbulletmd/silverbullet:2.11.0@sha256:<digest> tiny1:sb-tools
incus config device add --project lab-default tiny1:sb-tools tools disk \
  pool=default source=oci-tools-sops path=/tools readonly=true
incus exec --project lab-default tiny1:sb-tools -- /tools/sops --version
incus delete --force --project lab-default tiny1:sb-tools
```

**Phase 2, ciphertext push.** No merge. Push
`infra/silverbullet/secrets/silverbullet.yaml` from `main` into the persist
volume while the NixOS instance still mounts it read-write:

```bash
incus file push --project lab-default --mode 0640 --uid 0 --gid 0 \
  infra/silverbullet/secrets/silverbullet.yaml \
  tiny1:silverbullet/persist/etc/sops/silverbullet.yaml
```

The push is only for the future OCI guest; the running NixOS container reads its
own closure copy. Prove the guest key decrypts the pushed copy, not just the
operator's key:

```bash
tmp=$(mktemp -d)
incus file pull --project lab-default \
  tiny1:silverbullet/persist/etc/sops/age.key "$tmp/age.key"
incus file pull --project lab-default \
  tiny1:silverbullet/persist/etc/sops/silverbullet.yaml "$tmp/silverbullet.yaml"
SOPS_AGE_KEY_FILE="$tmp/age.key" sops -d "$tmp/silverbullet.yaml" | grep -q '^SB_USER:'
rm -rf "$tmp"
```

Do not start phase 3 until this passes: a wrong key or a missing file is a
restart loop after the flip.

**Phase 3, flip merge.** Rewrite `infra/silverbullet/default.nix` to the target
above and remove `nixosImages.silverbullet`. Keep `configuration.nix` until
phase 4 so this merge stays a one-file revert; it is simply not evaluated
without the `nixosImages` entry. Expect `tofu plan` to show
`-/+ incus_instance.silverbullet` and `- incus_image.silverbullet`, nothing
else. Apply. The volume devices are detached from the old instance and attached
to the new one; data and key stay.

**Phase 4, cleanup merge.** One release later, after a soak:

- delete `configuration.nix` and `secrets/silverbullet.yaml`;
- remove `/mnt/storage/silverbullet` from the restic paths if the directory is
  stale (the custom volume is already covered by
  `/var/lib/incus/storage-pools/default/custom/`);
- add a probe and alert for `http://silverbullet.incus:3000/.instance` (Alloy
  has no blackbox probe today) or record the gap;
- update the docs: the end-state gap list (tools volume exists, first
  digest-pinned OCI workload), E10's "host-level" wording (per remote and
  project), and `docs/decisions.md` (silverbullet no longer needs nesting;
  operator writes OCI rotation);
- tick this section.

### Verification

- `incus info --project lab-default tiny1:silverbullet` is `RUNNING`;
  `incus config show --project lab-default tiny1:silverbullet` shows the
  entrypoint string and no secret value.

- `incus exec --project lab-default tiny1:silverbullet -- curl -fsS
  http://127.0.0.1:3000/.instance` answers; that is the path the image's own
  `HEALTHCHECK` uses.

- `curl -s -o /dev/null -w '%{http_code}' https://silverbullet.home.hyshka.com/`
  is `401` without credentials, and the browser login works with the value from
  `silverbullet.yaml`. Confirm the app process actually received it:

  ```bash
  incus exec --project lab-default tiny1:silverbullet -- sh -c \
    'tr "\0" "\n" </proc/$(pidof silverbullet)/environ | grep ^SB_USER='
  ```

- `/data` lists the existing pages and an edit persists across
  `incus restart --project lab-default tiny1:silverbullet`.

- `tofu plan` is empty after apply apart from provider refresh noise.

- `nix run .#eval`, `nix run .#validate`, and `nix run .#lint` pass; the CI
  `tofu-plan` job shows the same replacement on the pull request.

- Renovate opens an `oci-github` PR for the image: it matches the existing
  regex manager, and the PR body is the smoke-test gate.

### Rollback

Revert the flip merge. `configuration.nix` is still present, so the revert is
one file. Build the NixOS image before apply so its store path exists:

```bash
nix build .#incusConfigurations.silverbullet.image \
  .#incusConfigurations.silverbullet.metadata
nix run .#apply
```

Tofu replaces the instance back to the NixOS image; the volumes, key, and data
stay attached. The tooling merge can stay: the tools volume is inert, and the
NixOS container reads the same ciphertext through its template.

Rollback only works while `secrets/silverbullet.yaml` still holds the secret the
NixOS container reads and the age key is still on the volume. That is the
one-release backward-compatibility window E4 asks for. The window ends when the
end-state E8 work removes `nixosImages` and `var.image_files`; after that,
rollback is a fresh migration, not a revert.

### Risks

- **Entrypoint coupling.** The argv copies the upstream entrypoint. A Renovate
  bump that changes it (drops tini, changes the script path) breaks startup.
  Digest pinning makes the bump explicit; smoke-test each bump and roll back
  with the previous digest.
- **Tools file replacement window.** Provider 1.2.1 deletes and re-uploads the
  file when the store path changes. A running instance that restarts inside that
  window has no `/tools/sops`. Restart the instance after an apply that changes
  the sops path, and keep the old path in the store until then.
- **Host-side push ownership.** A host-side push to a shifted volume writes the
  uid raw. The ciphertext is `0640` with the idmap base as uid; phase 0 records
  the host owner of the key and the rotation stops if it differs. A key push
  through the volume API at `0400` would be unreadable; the key path stays the
  instance push.
- **Space editors get code execution.** The image runs `CONTAINER_BOOT.md` from
  `/data` as bash on start, and SilverBullet's scripts run in the container.
  The per-workload key and the read-only secret mount are what limit the
  damage; nesting off is what keeps the read-only mount meaningful.
- **No crash supervision or alert beyond Incus.** `boot.autorestart` stops after
  ten restarts in a minute. Caddy's `reverse_proxy` has no health check, and no
  probe or alert mentions silverbullet today, so a decrypt or auth failure sits
  as a 502 with nobody paged. Phase 4 adds a probe or records the gap.
- **Restore can resurrect an old password.** See the restore step in the E10
  minimum.
- **OCI `incus rebuild` is untested.** Base rebuild recovery for OCI is
  `tofu apply -replace=incus_instance.silverbullet` (or `incus rebuild` if the
  digest-source question settles). The NixOS base and closure path do not apply
  to this instance.
- **Recorded deviations.** The tools volume is per (remote, project), not
  "host-level"; E10's wording now matches. A digest bump replaces the instance;
  E3's ignore-after-create is not built, and the end-state names replacement the
  OCI exception. There is no Nix assertion yet for "no nesting on an OCI secret
  volume"; the plan sets nesting off by construction, and phase 4 records the
  missing check.

### Rejected for this workload

- **Drop `SB_USER` and put basic auth in Caddy.** It makes the move
  secret-free, but any workload on the bridge could then read and write the
  space anonymously. The threat model treats application compromise as the
  common case.
- **`environment.SB_USER`.** Plaintext in state, and E10 rejects `environment.*`
  for secrets. `environment.SOPS_AGE_KEY_FILE` is a path, not a secret.
- **A derived image with sops baked in.** E10's fallback; it adds a full image
  artifact per sops change for an argv that `sops exec-env` can express.
- **A host bind for the tools binary.** It widens the disk allowlist beyond the
  four `/mnt/storage` roots and couples instance create to a host path.
- **A silverbullet-only helper that decrypts on the host.** It puts plaintext
  back on the host and makes the host a secret writer.

## Bindery migration

> **Built, not applied.** `infra/bindery/default.nix` holds the resources; the
> cutover below is operator work on `tiny1` because it copies existing state.

Bindery was the last workload in `media-arr` that needed no NixOS system
configuration: one upstream image, one config volume, one media bind, no
secret. Only podman kept it there.

### Decisions

- **`oci.uid`/`oci.gid`, not an entrypoint.** The image is distroless with
  `ENTRYPOINT ["/bindery"]` and `USER nonroot`, so Incus sets the process
  identity itself: `oci.uid = 999`, `oci.gid = 13000` replace podman's
  `--user 999:13000`. No `oci.entrypoint` is set, so the image entrypoint runs
  unchanged.
- **Keep `BINDERY_PUID`/`BINDERY_PGID`.** They are not user switches. The app
  checks them against the running ids and refuses to start on a mismatch, which
  turns a permission error on `/config` into a startup error.
- **Chown the volume root at creation.** `initial.uid`, `initial.gid`, and
  `initial.mode` on `bindery-config` set the root to `999:13000` and `0750`.
  On a shifted volume the value is the on-disk id, and `raw.idmap` maps host
  `999` to guest `999`, so the plain `999` is right. Incus applies this only
  when it creates the volume; it never repairs an existing owner.
- **Group write through a host default ACL.** Incus sets no umask for an OCI
  process and the distroless image has no shell or hook to set one.
  `BINDERY_DIR_MODE=inherit` makes bindery ask for `0777` on new directories
  without calling `chmod`; files are created with `0666`. The host sets a
  default ACL on the library roots in
  `hosts/nixos/tiny1/services/media.nix` granting the owning `mediacenter`
  group `rwx` and others `r-x`, so new directories land `2775` and files `0664`
  even under `022`, matching the old `--umask=0002`. Existing subdirectories
  get the same default ACL once in the cutover.
- **Allow restart.** `boot.autorestart = "true"` replaces the podman unit's
  `Restart=on-failure`; Incus leaves a stopped OCI container stopped otherwise.
  The cap is ten restarts a minute.
- **Drop loopback.** Download-client and indexer hosts are RFC1918 addresses
  after the move, and the app's SSRF policy already permits those;
  `BINDERY_DOWNLOAD_ALLOW_LOOPBACK` only relaxed the loopback ban that host
  networking needed.

### Cutover

The raw idmap needs `999` in `lab-default`'s `restricted.idmap.uid`. Preseed
merges and never revokes, so deploy the host change before the apply; without
it, the instance is rejected.

```bash
# Host deploy first: allow uid 999 and set the root default ACLs.
nh os switch          # or: ./deploy.sh switch tiny1

# Extend the default ACL to existing library subdirectories once.
sudo setfacl -R -d -m u::rwx,g::rwx,o::rx,m::rwx \
  /mnt/storage/mediacenter/media/books \
  /mnt/storage/mediacenter/media/audiobooks

# Create the volume first so the state copy lands before the first start.
nix run .#apply -- -target=incus_storage_volume.bindery-config

# Stop the old podman unit so the SQLite database is not copied mid-write.
incus exec --project lab-default tiny1:media-arr -- \
  systemctl stop podman-bindery

# On tiny1: copy the old podman data and give it the ids the guest sees.
pool=/var/lib/incus/storage-pools/default/custom
sudo cp -a "$pool/lab-default_media-arr-persist/var/lib/bindery/." \
  "$pool/lab-default_bindery-config/"
sudo chown -R 999:13000 "$pool/lab-default_bindery-config/"

# Replace media-arr and create the OCI instance.
nix run .#apply
```

`chown` covers the case where podman's nested user namespace stored the files
under different ids than `999:13000`; on a shifted volume with the raw idmap,
host `999:13000` is what the guest reads as `999:13000`.

The cutover also edits bindery's own database, which Nix does not own: point
the Prowlarr connection at `http://media-arr.incus:9696` and download clients at
`http://media-download.incus:8080` or `http://media-download.incus:8085`. A URL
left on `localhost` fails after the move because the instance no longer shares
the media-arr network namespace.

Delete `.../lab-default_media-arr-persist/var/lib/bindery` on the host once the
soak ends.

### Verification

- `incus info --project lab-default tiny1:bindery` is `RUNNING`, and
  `incus exec --project lab-default tiny1:bindery -- /bindery healthcheck`
  exits 0. The image has no shell, so the binary is called directly.
- `incus info --show-log --project lab-default tiny1:bindery` shows the PUID
  check passing and the database opening at `/config/bindery.db`.
- `curl -s -o /dev/null -w '%{http_code}' https://bindery.home.hyshka.com/`
  answers, and `/data/media/books` lists the existing library.
- A new import writes a file owned by `999:13000` with mode `0664` inside a
  `2775` directory, keeping group write; an end-to-end import reaches Prowlarr
  and the download client and the file appears in the library and to the media
  apps.
- `tofu plan` is empty after apply, and `nix run .#eval`, `validate`, and
  `lint` pass.

### Rollback

Revert the commit. `media-arr` returns with the `podman-bindery` unit and
rebuilds its image; the OCI instance is destroyed by the revert. If bindery
wrote since the cutover, stop it and copy the volume back first:

```bash
incus stop --project lab-default tiny1:bindery
pool=/var/lib/incus/storage-pools/default/custom
sudo cp -a "$pool/lab-default_bindery-config/." \
  "$pool/lab-default_media-arr-persist/var/lib/bindery/"
sudo chown -R 1000999:13000 \
  "$pool/lab-default_media-arr-persist/var/lib/bindery/"
```

The reverted `media-arr` has no uid `999` raw idmap, so guest uid `999` maps to
host `1000999`; the `chown` makes the copied files readable to the podman
`bindery` user. Group `13000` is raw-mapped by `media-arr` and stays unchanged.

The revert removes the volume from configuration too, and OpenTofu destroys a
removed resource even when it carries `prevent_destroy`. If the volume should
survive the rollback, run
`tofu state rm incus_storage_volume.bindery-config` before the revert apply and
delete it by hand once the copy is back.

### Risks

- **Volume root ownership is set once.** `initial.*` applies at creation only;
  if the root lands on the wrong id, bindery cannot open `/config/bindery.db`
  and restarts until the cap. Check `stat -c '%u %g'` on the volume directory
  before the first start; a wrong owner needs an explicit `chown` or a volume
  replace.
- **Digest bump replaces the instance.** E3's ignore-after-create is still not
  built; the end-state names replacement the OCI exception, and volumes
  survive. The same applies to any `oci.*` change.
- **`/data` is a host bind with no guard.** Tofu owns the device, not the tree.
  A wrong host path or a permission change shows up as an import failure, not
  as a plan diff.
- **No alert or probe.** Caddy has no health check for bindery and no alert
  mentions it, so a crash loop is a 502 nobody is paged for. `boot.autorestart`
  stops after ten restarts in a minute.
