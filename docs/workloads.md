# Workloads

This is the canonical overview for Incus workloads in this repository. The
workload contract and validation reference is
[../workloads/README.md](../workloads/README.md).

## Lifecycle

Host preseed provides the platform, a workload contract declares one workload,
apply and publish provision it, then activation follows the runtime:

```text
host NixOS preseed (manual host deploy)
  pools, bridges, profiles, restricted projects, allowlists, CI certificate trust
  platform.nix: cache, state, tiers, sopsKeyPath, hosts, baseTargets,
  inlineRoutes, ids
        |
        v
workload contract: workloads/<name>/default.nix
  workloads.<name> fields + optional raw resource fragments
  schema.nix, validate.nix, config.nix, resources.nix, units.nix, upgrade-tiers.nix
        |
        v
provision / publish
  apply:   nix run .#workloads -- apply
           OpenTofu root workloads/: instances, volumes, devices, ingress,
           base image resources and aliases
  publish: nix run .#publish
           NixOS workload closures to the signed Niks3 cache + numbered pins
        |
        +-- closure workload (runtime = nixos-container | nixos-vm)
        |     upgrade: nix run .#upgrade -- <name> or CI upgrade-tier
        |     copy closure, set profile, switch-to-configuration,
        |     verify /run/current-system, poll healthcheck
        |     tiers: platform.tiers (default, critical); hold excluded in CI
        |
        +-- OCI workload (runtime = oci)
              apply-time: image pinned by tag or digest, :latest rejected
              provider image change replaces the instance (RequiresReplace)
              no closure, no tier/hold, no upgrade health gating
              secrets: guest-decrypt from volume, manual rotation only
```

Host preseed owns platform resources. Workload apply never manages pools,
bridges, profiles, projects, or restrictions. `platform.nix` is the shared
source for fleet facts consumed by both host preseed and workloads.

Device grants on restricted projects follow least privilege: allow a device
class only when a workload in that project needs it. Preseed merges project
config and never revokes an omitted key, so removing a grant requires an
out-of-band `incus project unset <project> <key>`.

## Glossary

| Term | Meaning |
| --- | --- |
| Host | A NixOS machine listed once in `hosts/registry.nix` (`tiny1`, `starship`, `ashyn`, `scadrial`). Its config owns Incus preseed, including platform resources and restrictions. Hosts are deployed manually. |
| Remote | An Incus remote name. Host remotes (`tiny1`, `starship`) come from `hosts/registry.nix`; `images`, `oci-docker`, and `oci-github` are public provider remotes. A workload defaults to `tiny1`. |
| Project | A restricted Incus project declared under `platform.hosts.<host>.projects` and preseeded by that host (`lab-default`, `lab-gpu` on `tiny1`, `lab-ai` on `starship`). A workload defaults to `lab-default`. |
| Base image | A generic NixOS bootstrap image for `container` or `virtual-machine`, built from `modules/nixos/incus-base/` and imported by OpenTofu for each `platform.baseTargets` entry. It sets the project-scoped alias `nixos/base/<kind>`. It carries no workload, no sops, and no healthcheck. Existing instances keep their old base until an explicit `incus rebuild`. See [base-images.md](base-images.md). |
| OCI image | An upstream container image from `oci-docker` or `oci-github`, referenced by `oci.image` and pinned by tag or digest. It is not built or published here. The provider replaces the instance when the image changes. |
| Closure | The NixOS system toplevel built from `nixos.configuration` (`incusConfigurations.<name>.config.system.build.toplevel`). It is content-addressed, published to the signed cache, and activated by `upgrade`. `/nix` is not durable. |
| Instance | An Incus container or VM named `<name>`, managed by OpenTofu. A closure instance points at `nixos/base/<kind>` and ignores `image` after create; an OCI instance carries its pinned image. |
| Volume | An OpenTofu-managed custom `incus_storage_volume` with explicit `remote`, `project`, `name`, and `lifecycle.prevent_destroy = true`. It is durable state and survives rebuilds and instance replacement. Host binds under `/mnt/storage/...` remain host binds. |
| Secret ciphertext | A sops-encrypted payload. For NixOS workloads it lives in git under `workloads/<name>/secrets/` and enters the closure as ciphertext. For OCI workloads the committed source is under `workloads/<name>/secrets/` and the operator copies it to the workload's `/persist` volume, which is what the guest reads. Plaintext never enters git, state, plans, closures, or instance config. |
| Age identity | The workload's age private key at `/persist/etc/sops/age.key` on its own volume. It is generated outside CI and decrypted in the guest. The matching public recipient is in `.sops.yaml`; CI holds no sops key. |
| Tier | A CI activation group. `platform.tiers` is ordered `default`, then `critical`. A NixOS workload with `tier = "critical"` activates in `critical`; null or `default` activates in `default`. OCI workloads have no tier. |
| Hold | `tier = "hold"` excludes a NixOS workload from every CI tier. A local `nix run .#upgrade -- <name>` still activates it. |

## Ownership and lifetime

| Thing | Owner | Lifetime | How it changes |
| --- | --- | --- | --- |
| Host bootstrap and platform resources | NixOS host config and host preseed (`hosts/nixos/tiny1/services/incus.nix`, `hosts/nixos/starship/incus.nix`, `hosts/nixos/tiny1/incus-ids.nix`, common modules) | Host generation | Manual host deploy (`nh os switch` or `./deploy.sh`). Preseed re-applies on every boot; removed entries are retained until removed out of band. |
| Shared fleet facts | `platform.nix` | With the repo revision | Normal code change and evaluation. Consumed by host preseed and workload config. |
| Workload declaration | `workloads/<name>/default.nix` and its `configuration.nix` / secrets | Repository revision | Git change, then `lint`, `eval`, and `validate`. |
| OpenTofu state | `workloads/` root; S3 backend on `tiny1` SeaweedFS, bucket `nix-config-tofu`, key `infra/terraform.tfstate` | Long-lived | CI `tofu` runner with state keys, `TF_ENCRYPTION`, and project-scoped Incus certificate. |
| Base images and aliases | OpenTofu from the flake's `incusBaseImages` and `platform.baseTargets` | Replaceable, rare | Apply replaces the `incus_image` and alias; running instances keep the old base until manually rebuilt. |
| Workload foundation (instances, volumes, devices, ingress) | OpenTofu `workloads/` root | Long-lived; volumes guarded | Apply on `main`; `plan` shows any drift before merge. |
| Workload closure | CI `publish` to Niks3 on `tiny1` | Per revision; numbered pins and GC | Publish builds cache misses, uploads them, and rotates pins. Tofu declares no workload closure. |
| Activation and running system | `upgrade` and `upgrade-tier` | Per change | Copy closure, set profile, switch, verify toplevel, poll healthcheck. Forward-only; no automatic rollback. |
| Workload data | Custom volumes and declared host binds | Durable | Survives root rebuild and OCI replacement. Restic covers the declared volumes; see [recovery.md](recovery.md). |
| Secrets and age identity | Workload's own volume; ciphertext in git or on the OCI volume | Long-lived identity, rotated payloads | NixOS: re-encrypt, publish, upgrade. OCI: operator pushes ciphertext and restarts; see the runbook below. |
| OCI image | Upstream registry, pinned in `workloads/<name>/default.nix` | Upstream tag or digest | Digest bump replaces the instance through apply; volumes survive. |
| Future `cloud/` root | Separate manual-only OpenTofu root | Not created yet | Not wired into `workloads/` or CI. |

## Log shipping

NixOS workloads (`nixos-container` and `nixos-vm`) run Alloy and push their
systemd journal through the push-only proxy on `tiny1:3030` (`10.223.27.1:3030`
from `tiny1` workloads, `tiny1.tail7dfc7.ts.net:3030` from `starship`
workloads). Loki listens on loopback `127.0.0.1:3031`; Grafana and Prometheus
query it there. Journald streams carry `job="systemd-journal"`, `host` set to
the Incus host, `project`, `instance` set to the workload hostname, and the
journal's `unit`, `user_unit`, `boot_id`, and `level` labels. OCI images have no
journald; the Incus servers on `tiny1` and `starship` forward instance lifecycle
and server log events to the same Loki with `app="incus"`, `type`, `location`,
`instance` set to the Incus host, lifecycle `name`/`project`, and promoted
`level`/`action` labels. Application stdout inside OCI images is not captured.
`tiny1` allows TCP 3030 on `incusbr0` and `tailscale0`, and the tailnet ACL
allows `starship` to reach `tiny1` on TCP 3030. See [network.md](network.md)
and [decisions.md](decisions.md).

## Required invariants

These are enforced today by evaluation, validation, and CI.

- **Single sources.** Hosts are listed once in `hosts/registry.nix`. Fleet
  facts live in `platform.nix`. Host preseed owns platform resources and
  security-sensitive restrictions; workload config and OpenTofu never own
  them.
- **Typed declaration.** Every workload has one `workloads.<name>` entry and
  exactly one `resource.incus_instance.<name>`. The instance key, `name`,
  `remote`, `project`, and `profile` match the contract and
  `platform.hosts`. Closure runtimes set `nixos.configuration` and not `oci`;
  OCI runtimes set `oci.image` and not `nixos`.
- **Volumes.** Every `incus_storage_volume` sets `name`, explicit `remote`,
  explicit `project`, explicit `pool`, and `lifecycle.prevent_destroy = true`.
  It must be attached to an instance; its placement must exist in
  `platform.hosts` and match every attaching instance. Its `pool` must be
  accessible to that project in
  `platform.hosts.<remote>.projects.<project>.pools`; any declared disk-device
  `pool` is checked the same way, while host binds without `pool` are allowed.
  Removing the last consumer requires removing the volume in the same change.
  Pre-existing volumes whose provider state lacks `remote` keep
  `lifecycle.ignore_changes = [ "remote" ]`; without it the provider replaces
  them when the explicit `tiny1` value matches `default_remote`. Moving one of
  those volumes to another remote later needs an explicit state migration, not
  a config-only change.
- **Images.** Closure instances target a `platform.baseTargets` entry, use
  the alias `nixos/base/<kind>`, and list `"image"` in
  `lifecycle.ignore_changes`. OCI images must be pinned by tag or digest,
  must not use `:latest`, and must not set a tier or appear in
  `upgradeTiers`.
- **Identity.** `raw.idmap` entries must parse, map no host or container id
  `0`, stay inside the host's `restricted.idmap.uid`/`gid` allowlist and
  root `subUidRanges`/`subGidRanges`, and match the workload's pinned
  mappings. `oci.uid`/`oci.gid` and volume `initial.uid`/`initial.gid` must be
  allowed non-zero values for the workload. Numeric ids are preserved. A
  malformed host allowlist fails evaluation instead of disabling the check.
- **Ingress and devices.** Proxy endpoints are TCP or UDP with comma-separated
  single ports and no ranges, `bind` is host, `unix:` is rejected, and each
  listen port is declared in `workloads.<name>.ports` with the matching
  protocol. Routes are unique per
  remote and label; workload routes cannot point at a missing instance, and
  inline routes are rejected when their upstream host is `<name>.incus` for
  the route's label or a declared workload with no instance (external targets
  such as `haos.incus` stay allowed). `lab-ai` char devices must be `/dev/kfd`.
  `oci-tools-sops` mounts are read-only and only in `tiny1`/`lab-default`.
- **NixOS workload assertions.** Each workload closure disables sshd, enables
  Nix and switch, disables installer tools and `nixos-rebuild`, sets a
  healthcheck command, does not open TCP 22 directly or through
  `allowedTCPPortRanges`, and uses
  `platform.sopsKeyPath` for `sops.age.keyFile` through the shared
  `modules/nixos/workload-sops.nix`.
- **Dependencies and routes.** `depends_on` entries must name a declared
  `incus_instance`, `incus_storage_volume`, or `incus_image`. Inline Caddy
  routes live in `platform.inlineRoutes`; workload routes come from
  `workloads.<name>.routes`.
- **Secrets.** No sops payload plaintext enters git, state, plans, closures,
  or instance config. CI holds no sops key and never decrypts. OCI ciphertext
  rotation is manual.
- **Activation.** `upgrade` is the only activation verb for NixOS workloads.
  It is forward-only, stops its tier on a failed healthcheck, and never rolls
  back. Host deploys remain manual; CI applies workloads only.

## Workload exceptions

These are deliberate, documented exceptions to the normal workload policy.
They are not evaluated checks today; move an entry into code only when a
validation check consumes it.

| Workload | Policy | Reason | Removed when |
| --- | --- | --- | --- |
| `samba` | Host ports | SMB publishes TCP 139 and 445, and Avahi mDNS publishes UDP 5353; none are HTTP | Never, unless SMB is dropped |
| `forgejo` | Host ports | Git SSH on 2222 is not HTTP. Caddy's layer4 plugin could front one TCP port, but that makes ingress a dependency for git SSH; not adopted | Never, unless git SSH moves behind an ingress that owns the port |
| `syncthing` | Host ports | Sync uses TCP/UDP 22000, not HTTP; the GUI/API stays on the bridge | Never, unless Syncthing is dropped |
| `caddy` | Host ports | Owns TCP 80 and 443 by definition | Never |
| `openchamber` | Host ports | Exposed manually with `tailscale serve` on `starship`; `starship` has no ingress workload | `starship` gets an ingress workload |

`/mnt/storage` host binds and the settled OCI writable-ciphertext policy are
accepted policy, not workload exceptions.

## Tasks, files, commands, and checks

| Task | Files | Command | Check |
| --- | --- | --- | --- |
| Add or change a NixOS workload | `workloads/<name>/default.nix`, `configuration.nix`, `secrets/`, `.sops.yaml` | `nix run .#lint`; `nix run .#eval`; `nix run .#workloads -- validate`; `nix run .#workloads -- plan` | Evaluation and validation pass; plan has no unexpected change. CI main runs apply, publish, then upgrade tiers and polls the healthcheck. |
| Rotate a NixOS secret | `workloads/<name>/secrets/*` | Re-encrypt with sops; merge to `main` (CI runs publish then upgrade) or run `nix run .#publish` then `nix run .#upgrade -- <name>` | Tofu plan stays empty; the new closure's healthcheck passes. |
| Add or bump an OCI workload/image | `workloads/<name>/default.nix`, raw instance and volume blocks | `nix run .#workloads -- plan`; merge to `main` | Plan shows the intended instance replacement; volumes survive; no tier or upgrade job handles it. |
| Rotate an OCI secret | `workloads/<name>/secrets/*` and the workload `/persist` volume | Follow the manual OCI runbook below | The volume copy matches the committed ciphertext; the app restarts and decrypts. |
| Change host or platform config | `hosts/nixos/<host>/`, `platform.nix`, `hosts/nixos/tiny1/incus-ids.nix` | Manual host deploy: `nh os switch` or `./deploy.sh switch <host>`; `nix run .#eval` | Manual post-deploy check; CI never deploys hosts. |
| Decommission a workload | Remove `workloads/<name>/`, route/port references, and the last-consumer shared volume module | `nix run .#eval`; `nix run .#workloads -- plan`; `nix run .#workloads -- apply` | Evaluation rejects orphaned volumes or routes; apply removes the instance and its volumes together. Do not remove guards separately. |
| Reset a NixOS workload | None | `incus rebuild --project <project> <remote>:nixos/base/<kind> <remote>:<name>` then `nix run .#upgrade -- <name>` | `/run/current-system` equals the target toplevel; healthcheck passes; volumes stay attached. |
| Check live drift | None | `nix run .#workloads -- plan -detailed-exitcode` | Exit 0 when empty; exit 2 fails the drift job. |
| Change CI runners | `hosts/nixos/starship/forgejo-runner.nix`, starship secrets, [ci-runners.md](ci-runners.md) | Manual `starship` deploy | Four runners online with labels `validate:host`, `tofu:host`, `publish:host`, `upgrade:host`; PR validate is credentialless. |

## Operator prerequisites

- **Starship storage pool.** Starship's `default` pool is preseeded as
  `btrfs` at `/var/lib/incus/disks/default.img` with size `100GiB`, matching
  the existing live pool. Deploying `starship` should leave the pool unchanged;
  verify it after the manual host deploy.
- **CI runner registration.** `validate:host`, `publish:host`, and
  `upgrade:host` are new runner registrations; `tofu:host` keeps its existing
  UUID. Register the three new runners in Forgejo, add
  `forgejo-validate-runner-token`, `forgejo-publish-runner-token`, and
  `forgejo-upgrade-runner-token` to `hosts/nixos/starship/secrets.yaml`,
  replace the placeholder UUIDs in
  `hosts/nixos/starship/forgejo-runner.nix`, deploy `starship` manually, and
  confirm all four runners are online. Exact steps and placeholders are in
  [ci-runners.md](ci-runners.md). Until the tokens exist, `sops-install-secrets`
  fails on `starship`.
- **Pinchflat is digest-only and replaces on change.** Pinchflat uses
  `oci-github:kieraneglin/pinchflat@sha256:01b4f98aabaf3f5fe394213f7a32578c9e84e42080f52e2f8334021a4473b202`
  because only the `latest` tag referenced it, and `:latest` is rejected.
  The provider's `image` attribute requires replacement, so changing the
  digest destroys and recreates the instance; declared volumes survive.
- **Live plan check.** Before applying the renamed root or contract changes,
  run `nix run .#workloads -- plan` with live credentials and state. Resource
  addresses and volume names are preserved and the backend state key remains
  `infra/terraform.tfstate`; the plan must show no resource address or name
  changes and no unexpected updates or replacements. Apply builds generic base
  artifacts but no workload closure.

## Manual OCI secret rotation

OCI workloads have no sops agent and no closure rebuild for secrets. CI holds
no sops key and there is no rotation script. The operator uses their age key
and Incus access:

1. Update the source ciphertext for the workload's age recipient in
   `workloads/<name>/secrets/<file>.yaml`. The `.sops.yaml` rule encrypts for
   the workload recipient and the operator:

   ```bash
   sops --config ./.sops.yaml workloads/<name>/secrets/<file>.yaml
   ```

   Or encrypt a new plaintext file into the source path. `--filename-override`
   selects the `.sops.yaml` creation rule and the output type because the
   redirection target is not visible to sops:

   ```bash
   sops --config ./.sops.yaml --encrypt \
     --filename-override workloads/<name>/secrets/<file>.yaml \
     --input-type yaml --output-type yaml \
     plaintext.yaml > workloads/<name>/secrets/<file>.yaml
   ```

2. Push the ciphertext to the workload's persist custom volume at the volume
   root path `/etc/sops/<file>.yaml`; the guest mounts that volume at `/persist`
   and reads `/persist/etc/sops/<file>.yaml`. Use the workload's process
   uid/gid and mode `0400`; unset `oci.uid`/`oci.gid` values are root `0:0`.
   Current non-root secret-bearing examples are `pinchflat` `998:13000` and
   `immich-kiosk` `65532:65532`. The volume is `<name>-persist` on pool
   `default` for every current secret-bearing OCI workload; writing the custom
   volume works even when the guest mounts `/persist` with `readonly = "true"`:

   ```bash
   incus storage volume file push --project <project> \
     --uid <oci.uid> --gid <oci.gid> --mode 0400 --create-dirs \
     workloads/<name>/secrets/<file>.yaml \
     <remote>:default <name>-persist/etc/sops/<file>.yaml
   ```

3. Restart the instance. OCI activation is apply-time; do not run `upgrade`:

   ```bash
   incus restart --project <project> <remote>:<name>
   ```

4. Verify the volume copy and the app. Pull the file back from the volume and
   compare it with the committed ciphertext; this needs no guest tools and
   works for distroless images such as `immich-kiosk`:

   ```bash
   incus storage volume file pull --project <project> \
     <remote>:default <name>-persist/etc/sops/<file>.yaml - \
     | cmp -s - workloads/<name>/secrets/<file>.yaml
   ```

   The comparison exits 0 when the copy matches. Then check the workload route
   or its app log (`incus info --project <project> --show-log
   <remote>:<name>`) to confirm the decryptor started the service. The push
   flags set the uid/gid/mode; a wrong identity makes `sops` fail to read the
   file, which the restart/log check catches. If it fails, confirm the age key
   is present at volume root `/etc/sops/age.key` with the same identity and
   `0400`. Commit only the re-encrypted ciphertext; never commit the private
   key or add a CI key.

## Host deploys and the future cloud root

Host NixOS changes, including Incus preseed changes, are deployed manually.
`nh os switch` rebuilds and switches the current host; `./deploy.sh switch
<host>` builds locally, copies the closure to `root@<host>`, and runs the
action through `nh os` (`build` and `boot` are also available). CI applies
workloads only and never deploys a host. A workload apply must not depend on a
new host profile.

`cloud/` is a future separate OpenTofu root for cloud resources. It is not
created yet and is not wired into the `workloads/` app or CI; when added, it is
applied manually and kept separate from the workload root.

## Further reading

This document and [../workloads/README.md](../workloads/README.md) describe
the current tree. Settled choices are recorded in [decisions.md](decisions.md).
Activation and healthcheck details are in [upgrade.md](upgrade.md); base
images in [base-images.md](base-images.md); cache and pin behavior in
[cache.md](cache.md); CI credentials in [ci-runners.md](ci-runners.md).
