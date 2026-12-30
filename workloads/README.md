# Incus workloads

`workloads/` is one Terranix/OpenTofu root. Each workload has one directory
under it and one typed entry in `workloads.<name>`. Terranix renders the
contract and the raw resource fragments into OpenTofu JSON. OpenTofu owns
instances, volumes, devices, ingress wiring, and generic base image resources;
it does not own workload closures. `workloads/oci-tools/` is shared OCI
tooling, not a workload.

This file is the contract and validation reference. The architecture overview,
lifecycle, and operator runbooks are in
[`../docs/workloads.md`](../docs/workloads.md).

## Contract: `workloads.<name>`

`workloads/<name>/default.nix` sets one `workloads.<name>` entry. The schema
is `workloads/schema.nix`; composition is `workloads/config.nix`; evaluation
fails on any validation violation from `workloads/validate.nix`.

| Field | Values |
| --- | --- |
| `runtime` | Required: `nixos-container`, `nixos-vm`, or `oci`. |
| `remote` | Incus remote; default `tiny1`. Must exist in `platform.hosts`. |
| `project` | Incus project; default `lab-default`. Must exist under `platform.hosts.<remote>.projects`. |
| `ports` | List of `{ port; protocol; interfaces; }` host firewall entries. `protocol` defaults to `tcp`; `interfaces` defaults to all. Host-local listeners use `interfaces = [ "lo" ]`. A proxy listen port must be declared here with the matching protocol. |
| `routes` | Attribute set of DNS label to `{ port; }`. Exposes `http://<name>.incus:<port>` as `<label>.home.hyshka.com` through host Caddy. |
| `profile` | Incus profile for the generated instance, or `null` (default) to omit `profiles` and use the project default. A set profile must be listed in `platform.hosts.<remote>.projects.<project>.profiles`; when null, that list must include `default`. |
| `tier` | `null` (default, treated as `default`), `default`, `critical`, or `hold`. Used only for NixOS activation tiers. `hold` excludes the workload from every CI tier; local `upgrade` ignores it. OCI workloads must leave this null. |
| `nixos` | `{ configuration = <NixOS module>; }` for `nixos-container` and `nixos-vm`. Required for those runtimes and forbidden for `oci`. |
| `oci` | `{ image = "<reference>"; type = "container" \| "virtual-machine" \| null; }` for `oci`. Required for `oci` and forbidden for the NixOS runtimes. `image` must be pinned by tag or digest and must not contain `:latest`; `type = null` leaves the provider default. |

Additional contract rules:

- `nixos-container` and `nixos-vm` closures are built as units in
  `_meta.incusUnits`; their generated instance plus `nixos.configuration`
  form the closure.
- The contract must have exactly one matching
  `resource.incus_instance.<name>`. The instance `name` equals the key, and
  `remote`, `project`, and `profiles` must match the contract.
- `tier = "critical"` opts a NixOS workload into the `critical` tier; `hold`
  removes it from both CI tiers. `platform.tiers` is the ordered tier list.
  OCI workloads are not in `upgradeTiers` and must not set a tier.
- A NixOS closure's remote, project, and kind
  (`container` or `virtual-machine`) must exist in `platform.baseTargets`.

## App interface

`nix run .#workloads -- <command>` wraps `scripts/tofu.sh` with the generated
`config.tf.json`, `tofu-vars.json` (the `base_image_files` map passed through
`TOFU_VAR_FILE`), and root `workloads/`. The generated OpenTofu config, var
file, and state are never committed; the lockfile
`workloads/.terraform.lock.hcl` is. Locally the app symlinks `config.tf.json`
in the root; in CI it creates a temporary directory, symlinks `config.tf.json`
there, copies the lockfile, and runs init with `-lockfile=readonly`.

| App or command | Does |
| --- | --- |
| `workloads plan` | Previews changes. A PR labelled `tofu-plan` runs this with `-refresh=false`; drift runs `plan -detailed-exitcode`. |
| `workloads apply` | Applies the workload root. CI runs this on `main` after merge. |
| `workloads destroy` | Removes unguarded resources and fails on guarded volumes. |
| `workloads validate` | Runs `tofu init -backend=false` and `tofu validate`. Needs no credentials and builds no closure. |
| `workloads force-unlock` | Releases a stale state lock. |
| `workloads import` | Runs `tofu import` on one resource. |
| `eval` | Evaluates every host, home, and workload unit and fails on warnings. |
| `publish` | Builds each NixOS workload toplevel, uploads cache misses to Niks3, and rotates numbered pins. |
| `upgrade <name>` | Copies and switches one NixOS workload closure, verifies `/run/current-system`, and polls its healthcheck. An already-live guest skips copy, profile set, and switch but still polls the healthcheck. |
| `upgrade-tier <tier>` | Activates one tier in name order, stopping at the first failure. CI loops `upgradeTierOrder`. |
| `cache-pins` | Rotates retention pins manually or from publish. |

The backend is S3 on `tiny1` SeaweedFS: bucket and endpoint come from
`platform.state`; the state key is `infra/terraform.tfstate`. Credentials come
from `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`; state encryption comes
from `TF_ENCRYPTION`. `skip_s3_checksum = true` is required because SeaweedFS
does not support the AWS chunked checksum trailer. Local runs use the
operator's Incus configuration; CI runners read systemd credentials. See
[`../docs/ci-runners.md`](../docs/ci-runners.md).

## Raw resource escape hatches

The contract does not reproduce the full Incus device or volume schema. Keep
the unusual parts in raw resources in the same workload module:

- `resource.incus_instance.<name>` adds `config`, `device`, and `depends_on`
  fragments. The generator supplies `name`, `remote`, `project`, `image`,
  `type` default, closure `lifecycle.ignore_changes = [ "image" ]`, closure
  `depends_on` on the base image, and optional `profiles`. Do not override
  those fields in a way that breaks the contract. Instance, device, and
  volume rules live in `workloads/validation.nix`.
- `resource.incus_storage_volume.<key>` is always explicit. Set `name`,
  `pool`, `remote`, `project`, and `lifecycle.prevent_destroy = true`; attach
  it to a `disk` device on an instance in the same remote/project. A shared
  volume stays in its own module (for example `workloads/oci-tools/`) and must
  stay declared until its last consumer is removed. Pre-existing
  volumes whose provider state lacks `remote` keep
  `lifecycle.ignore_changes = [ "remote" ]`: the Incus provider sees adding
  `remote = "tiny1"` to a state without it as a replacement even when it
  matches `default_remote`. Keep both fields on those volumes; moving one to a
  different remote later needs an explicit state migration, not a config-only
  change.

## Platform boundary

Host preseed owns platform resources and restrictions: networks, pools,
profiles, restricted projects, device allowlists, idmap allowlists, and CI
certificate trust. The host files (`hosts/nixos/tiny1/services/incus.nix`,
`hosts/nixos/starship/incus.nix`, `hosts/nixos/tiny1/incus-ids.nix`, common
modules) stay the owner of security-sensitive settings. `platform.nix` holds
the shared fleet facts
consumed by both host preseed and workload config: cache, state, tiers,
`sopsKeyPath`, host bridges/pools/projects, `baseTargets`, `inlineRoutes`, and
ids.

The workload root owns no platform resource and uses the project-scoped
certificate, not an admin credential. Generic base images are the only
`incus_image` resources tofu owns, one per opted-in
`remote`/`project`/`kind` in `platform.baseTargets`; their project-scoped
alias is `nixos/base/<kind>`. They are bootstrap-only and get no Niks3 pin.
See [`../docs/base-images.md`](../docs/base-images.md).

Ingress is derived in Nix. Workload routes come from
`workloads.<name>.routes`; non-workload routes are `platform.inlineRoutes`.
The flake exports `workloadMetadata` (remote, project, cacheUrl, routes,
activation) and
`exposedPorts` (host firewall entries from `ports`) without evaluating
workload closures. Caddy imports the metadata; the host imports
`hosts/common/infra-ports.nix` for firewall entries.

## OCI apply-time policy

OCI workloads are provisioned by OpenTofu and never enter the closure
pipeline:

- Pin `oci.image` by version tag or digest; `:latest` is rejected. A digest
  change is a replacement: OCI instances have no `ignore_changes` on `image`,
  so apply destroys and recreates the instance. Volumes survive. `incus
  rebuild` is manual recovery only.
- No tier or hold; OCI workloads are not in `incusUnits`, `upgradeTiers`, or
  the healthcheck/upgrade path.
- OCI workloads are secret-free by default. A secret-bearing OCI workload mounts
  the shared `oci-tools-sops` volume read-only, runs `/tools/sops exec-file`
  or `exec-env` in `oci.entrypoint`, and keeps its own age key and ciphertext
  on its `/persist` volume. The tools volume is only in `tiny1`/`lab-default`;
  `immich-kiosk` mounts it at `/usr/bin` as well as `/tools` because its
  `/bin` lacks a shell. CI holds no sops key; rotation is the manual runbook in
  [`../docs/workloads.md`](../docs/workloads.md).
- Images come from upstream registries and are not built or published by this
  pipeline. `pinchflat` is digest-only because only its `latest` tag is
  available.

## Validation rules

`workloads/validate.nix` is the entrypoint; it exposes `portType` and
`allViolations` from `workloads/validation.nix`. `workloads/config.nix`
turns violations into top-level `assertions`. Run `nix run .#eval` to check;
the validator code is the source of truth for individual rules. Sops
recipient checks live in `scripts/check-sops.sh`.

## State, secrets, and VMs

- App state lives in guarded `incus_storage_volume` resources on the
  `default` pool, mounted at `/persist` or the app's data path.
  `security.shifted = "true"` is set only for ownership-pinned volumes and
  volumes shared across differing ID maps; single-attached volumes leave the
  default `false`. A secret-bearing NixOS workload gets its age recipient in
  `.sops.yaml` and its ciphertext under
  `workloads/<name>/secrets/`; the shared
  `modules/nixos/workload-sops.nix` sets `sops.age.keyFile` to
  `platform.sopsKeyPath` and configs do not repeat it. A workload without
  app state still gets a `<name>-persist` volume for the key. The operator
  provisions the age key on the workload volume; OCI rotation uses the
  volume-level push in the manual runbook in
  [`../docs/workloads.md`](../docs/workloads.md). CI holds no sops key.
- Shared media uses host binds from `/mnt/storage` because several workloads
  read the same tree. Bulk media stays on the bind for now; moving it into a
  volume is an open option, not a settled decision.
- VMs set `config."security.secureboot" = "false"` because the images carry an
  unsigned UKI. `/persist` is an Incus filesystem volume shared over virtiofs
  and mounted with `neededForBoot`; the sops activation phase reads
  `/persist/etc/sops/age.key` from it. Keep it a filesystem volume mounted
  from initrd; a block volume, ext4, or in-guest `mkfs` leaves the key
  unreadable.
- `forgejo-docker-runner` keeps disposable scratch on the VM root disk under
  `/var/lib/forgejo-cache` (Podman graphroot and Renovate cache). It runs only
  container jobs; Nix jobs run on Starship's host runners (`validate`, `tofu`,
  `publish`, and `upgrade`), never inside `forgejo-docker-runner` containers.
  tiny1's pools are `dir`, and virtiofs is slow for many small files.
  `/persist` stays on virtiofs and is backup-worthy.
- Starship's default storage pool preseed matches the existing live pool:
  `btrfs` image-backed at `/var/lib/incus/disks/default.img`, size `100GiB`.
  Deploying starship should leave the pool unchanged; verify it after deploy.

### Calibre user database

`calibre-users.sqlite` is a sops binary secret. To regenerate it after a user
change or password reset:

1. Run `calibre-server` with auth disabled.

2. Create or update the users database:

   ```bash
   calibre-server --userdb ./calibre-users.sqlite --manage-users
   ```

3. Encrypt the database:

   ```bash
   sops -e ./calibre-users.sqlite \
     > workloads/calibre/secrets/calibre-users.sqlite
   ```

## Decommission

Remove `workloads/<name>/` and every reference to it (routes, ports, host
imports) in one change. Deleting the module removes its `incus_instance`, the
volumes declared there, and their `lifecycle.prevent_destroy` guards
together. Shared volumes declared in their own module, such as
`oci-tools-sops`, stay while another workload consumes them; removing the
last consumer also requires removing the shared volume's module, such as
`workloads/oci-tools/`, in the same change. Evaluation rejects an orphaned
volume or route until then.

Run `nix run .#eval`, then `nix run .#workloads -- apply`; the apply drops the
removed instance and its volumes. Do not run `nix run .#workloads -- destroy`
or delete guards separately.
