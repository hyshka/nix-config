# Incus workloads

Each workload has one directory. Terranix renders these modules into
OpenTofu JSON. OpenTofu owns instances, volumes, devices, and ingress
wiring. OpenTofu does not own workload artifacts. `workloads/oci-tools/` is shared
OCI tooling, not a workload.

This file describes the current tree. See
[`../docs/plans/end-state.md`](../docs/plans/end-state.md) for the target
model.

## A workload

`workloads/<name>/default.nix` sets `nixosImages.<name>`. `workloads/config.nix`
generates the workload's `incus_instance`, backed by the project-scoped base
alias `nixos/base/<kind>` and ignoring `image` after create. Add anything the
generator does not cover as a plain `resource` block in the same file, such as
storage volumes and extra devices. OpenTofu merges that block with the
generated config.

An OCI workload sets no `nixosImages` entry: it is a hand-written
`resource.incus_instance` with a configured OCI remote image (for example
`oci-docker:` or `oci-github:`) pinned by digest plus its own volumes and
devices, as `byparr` and `bindery` show. OCI instances have no `ignore_changes`
on `image`, so a digest bump replaces the instance through tofu.
`workloads/config.nix` generates an `incus_instance` only for `nixosImages`
entries; generic base images come from `platform.baseTargets` in
`platform.nix`. An OCI
workload that needs a proxy listener declares its host firewall and listener
ports in `workloadPorts.<name>`.

| Field | Values |
| --- | --- |
| `configuration` | NixOS module for the workload |
| `kind` | `container` by default, or `virtual-machine` |
| `remote` | `tiny1` by default, or `starship` |
| `project` | `lab-default` by default, `lab-gpu`, or `lab-ai` |
| `ports` | Host firewall entries for services the workload publishes |
| `critical` | Boolean; `true` opts the workload into the CI `critical` tier. Default `false` puts it in `default`. |
| `hold` | Boolean; `true` excludes the workload from both CI tiers. Default `false`. A local `nix run .#upgrade -- <name>` ignores `hold`. |

The flake exports `upgradeTiers` from these flags. CI skips held workloads in
both tiers; a local `upgrade` runs one named workload regardless of `hold`.
Every `ports` entry sets `port` and `protocol`. `protocol` defaults to
`tcp`. The entry also accepts optional `interfaces`, which default to all
interfaces. Host-local listeners declare the port with `interfaces = [ "lo" ]`
so no external firewall exposure is added. The generator does not create Incus
`proxy` devices. Define them per instance in
`resource.incus_instance.<name>.device`. Every proxy `listen` and `connect`
endpoint must be `tcp:<address>:<port>[,<port>...]` or
`udp:<address>:<port>[,<port>...]` with comma-separated single ports and no
ranges. Each `listen` port and protocol must be declared in the workload's
`ports`; `workloads/config.nix` rejects `bind=instance`, `unix:` listen or connect
addresses, malformed endpoints, and undeclared listen ports.

`workloads/config.nix` also validates workload identities. Every `raw.idmap`
entry (`uid`, `gid`, `both`) must map host ids allowed by the project's
`restricted.idmap.uid`/`restricted.idmap.gid` preseed values, stay inside root's
`subUidRanges`/`subGidRanges`, avoid host and container id `0`, and match the
workload's pinned mappings. tiny1's ranges and project allowlists live in
`hosts/nixos/tiny1/incus-ids.nix` and feed both host preseed and this check.
Container `oci.uid`/`oci.gid` and volume `initial.uid`/`initial.gid` are checked
against per-workload allowed values when set, not host subuid ranges.

Each workload declares its HTTP ingress in `workloadRoutes.<name>`, mapping
a DNS label under `home.hyshka.com` to the HTTP port the workload listens on
inside the local Incus bridge. Routes belong in the workload module, not in
`workloads/caddy/configuration.nix`. The flake exports the derived
`workloadMetadata` output, and Caddy imports it without evaluating workload
closures.

Inline Caddy routes live in `platform.inlineRoutes` in `platform.nix` and
are not derived from a workload. Evaluation rejects an inline route whose
upstream host is `<name>.incus` when `<name>` is the route's own label or a
declared workload and no `resource.incus_instance.<name>` exists, so
removing a workload cannot leave its inline route dangling. An inline route
that points at an instance this repository does not manage, such as the
Home Assistant route to `haos.incus`, or at a host address is left alone.

A device passthrough needs a project that allows the device. Use `lab-gpu`
for a GPU on `tiny1` and `lab-ai` for `/dev/kfd` on `starship`. Preseed the
project on the workload's remote. A hand-written resource such as
`incus_storage_volume` sets `project` itself. Only the generated
`incus_instance` inherits the workload's default project.

Keep a module for host-side services beside `configuration.nix`. For
example, `workloads/samba/host.nix` provides discovery for a NATed container.
The host imports that module.

## Artifacts

- Each workload exposes its NixOS system and toplevel as one unit in
  `_meta.incusUnits`.
- The flake projects these units as `incusConfigurations`, exposing the
  flattened NixOS system configuration plus `toplevel`.
- Generic base images are built in `incusBaseImages` for each architecture and
  kind present in `platform.baseTargets` in `platform.nix`, and their
  paths are passed as `var.base_image_files`. OpenTofu creates one
  `incus_image` per opted-in `remote`/`project`/`kind` and sets the
  project-scoped alias `nixos/base/container` or
  `nixos/base/virtual-machine`. Base images are the only `incus_image`
  resources tofu owns. They are bootstrap-only and get no Niks3 pin. Generated
  NixOS instances point at the alias and ignore `image` after create. See
  [`../docs/base-images.md`](../docs/base-images.md).
- The flake also exports `incusBaseSmoke` for manual bootstrap validation on
  disposable instances; the procedure is in
  [`../docs/base-images.md`](../docs/base-images.md).
- `nix run .#eval` evaluates every host, home, and workload unit. It does not
  build workload toplevels or activation closures. CI runs it on pull
  requests. It is not a main-branch gate.
- `publish` builds each workload toplevel and uploads cache misses to the
  signed closure cache. `upgrade` copies and switches a NixOS workload closure
  and polls its healthcheck; see [`../docs/upgrade.md`](../docs/upgrade.md).
  There is no `conformance` app yet.
- Closure activation must work before a `flake.lock` bump lands; a lock bump
  changes workload closures and base images.

## State

- App state lives in an `incus_storage_volume` on the `default` pool,
  mounted at `/persist` or the app's data path. Set
  `security.shifted = "true"` and `lifecycle.prevent_destroy = true`.
- A secret-bearing workload sets `sops.age.keyFile` to
  `/persist/etc/sops/age.key`. Give it one age recipient in `.sops.yaml`.
  A workload without app state still gets a `<name>-persist` volume for the
  key. The operator pushes the key into the running instance. CI holds no
  sops key.
- Shared media uses a host bind from `/mnt/storage` because several
  workloads read the same tree. Bulk media stays on the bind for now.
  Moving it into a volume is an open option, not a settled decision.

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

Networks, pools, profiles, and restricted-project settings belong to the
host's `virtualisation.incus.preseed`, not to OpenTofu.

Starship's live `default` storage pool is `btrfs` image-backed, while its
preseed declares a `dir` pool. Preseed overwrites existing entities on every
boot, so migrate or replace the existing `default` pool before deploying
starship with this preseed entry, and verify the pool on deploy.

## VMs

- Set `config."security.secureboot" = "false"`. The images carry an
  unsigned UKI.
- `/persist` is an Incus filesystem volume shared over virtiofs and mounted
  with `neededForBoot`. The sops activation phase reads
  `/persist/etc/sops/age.key`. Keep it a filesystem volume mounted from the
  initrd. A block volume, ext4, or an in-guest `mkfs` leaves the key
  unreadable.
- `forgejo-docker-runner` keeps disposable scratch on the VM root disk under
  `/var/lib/forgejo-cache`. That scratch holds podman's graphroot and the
  Renovate cache. The VM runs only container jobs; Nix jobs such as lint and
  tofu validate run on Starship's `validate` host runner. tiny1's pools are `dir`,
  and virtiofs is slow for many small files. `/persist` stays on virtiofs and
  is backup-worthy.

## Tofu state

The S3 backend is on `tiny1`'s SeaweedFS, reached over the tailnet at
`http://tiny1.tail7dfc7.ts.net:8333`. Use bucket `nix-config-tofu` and
store state under `infra/terraform.tfstate`. Credentials come from
`AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. State encryption comes
from `TF_ENCRYPTION`.

## Commands

| App | Does |
| --- | --- |
| `plan` | Previews changes. CI also plans on pull requests labelled `tofu-plan`. |
| `apply` | Applies changes. CI runs this on merge to `main`. |
| `destroy` | Removes unguarded resources and fails on guarded volumes. |
| `validate` | Runs `tofu validate`. Needs no credentials and builds no closure. |
| `force-unlock` | Releases a stale state lock. |
| `import` | Runs `tofu import` on one resource. |
| `eval` | Evaluates every host, home, and workload unit. |
| `publish` | Builds workload closures, uploads cache misses, and rotates pins. |
| `upgrade` | Copies and switches one NixOS workload closure, verifies `/run/current-system`, and polls its healthcheck. An already-live guest skips copy, profile set, and switch but still runs the healthcheck. |
| `upgrade-tier` | Runs one activation tier (`default` or `critical`) in name order, stopping at the first failure. Used by CI. |

Local runs authenticate with the CI client certificate through `$INCUS_CONF`.
The upgrade script tests run locally with `bash scripts/test-upgrade.sh`.

## Decommission

Remove `workloads/<name>/` and every reference to it in one change. Deleting the
module removes its `incus_instance`, the volumes declared there, and their
`lifecycle.prevent_destroy` guards together. Shared volumes declared in their
own module, such as `oci-tools-sops`, stay while another workload consumes
them. Removing their last consumer also requires removing the shared volume's
module, such as `workloads/oci-tools/`, in the same change; evaluation rejects the
orphaned volume until then.

Run `nix run .#eval`, then `nix run .#workloads -- apply`; the apply drops the
removed instance and its volumes. Do not run `nix run .#workloads -- destroy`
or delete guards separately.

Evaluation rejects any `incus_storage_volume` missing
`lifecycle.prevent_destroy = true` or not attached to an `incus_instance`, so a
partial removal cannot leave a guarded volume orphaned.
