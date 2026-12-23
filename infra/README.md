# Incus workloads

Each workload has one directory. Terranix renders these modules into
OpenTofu JSON. OpenTofu owns instances, volumes, devices, and ingress
wiring. OpenTofu does not own workload artifacts. `infra/oci-tools/` is shared
OCI tooling, not a workload.

This file describes the current tree. See
[`../docs/plans/end-state.md`](../docs/plans/end-state.md) for the target
model.

## A workload

`infra/<name>/default.nix` sets `nixosImages.<name>`. `infra/config.nix`
generates the workload's `incus_image` and `incus_instance`. Add anything
the generator does not cover as a plain `resource` block in the same file,
such as storage volumes and extra devices. OpenTofu merges that block with
the generated config.

An OCI workload sets no `nixosImages` entry: it is a hand-written
`resource.incus_instance` with a configured OCI remote image (for example
`oci-docker:` or `oci-github:`) plus its own volumes and devices, as `byparr`
and `bindery` show. `infra/config.nix` generates an `incus_image` and an
`incus_instance` only for `nixosImages` entries. An OCI workload that needs a
proxy listener declares its host firewall and listener ports in
`workloadPorts.<name>`.

| Field | Values |
| --- | --- |
| `configuration` | NixOS module for the workload |
| `kind` | `container` by default, or `virtual-machine` |
| `remote` | `tiny1` by default, or `starship` |
| `project` | `lab-default` by default, `lab-gpu`, or `lab-ai` |
| `ports` | Host firewall entries for services the workload publishes |

Each `ports` entry sets `port` and `protocol`. `protocol` defaults to
`tcp`. The entry also accepts optional `interfaces`, which default to all
interfaces. Host-local listeners declare the port with `interfaces = [ "lo" ]`
so no external firewall exposure is added. The generator does not create Incus
`proxy` devices. Define them per instance in
`resource.incus_instance.<name>.device`. Every proxy `listen` and `connect`
endpoint must be `tcp:<address>:<port>[,<port>...]` or
`udp:<address>:<port>[,<port>...]` with comma-separated single ports and no
ranges. Each `listen` port and protocol must be declared in the workload's
`ports`; `infra/config.nix` rejects `bind=instance`, `unix:` listen or connect
addresses, malformed endpoints, and undeclared listen ports.

Each workload declares its HTTP ingress in `workloadRoutes.<name>`, mapping
a DNS label under `home.hyshka.com` to the HTTP port the workload listens on
inside the local Incus bridge. Routes belong in the workload module, not in
`infra/caddy/configuration.nix`. The flake exports the derived
`workloadMetadata` output, and Caddy imports it without evaluating workload
closures.

A device passthrough needs a project that allows the device. Use `lab-gpu`
for a GPU on `tiny1` and `lab-ai` for `/dev/kfd` on `starship`. Preseed the
project on the workload's remote. A hand-written resource such as
`incus_storage_volume` sets `project` itself. Only the generated
`incus_instance` inherits the workload's default project.

Keep a module for host-side services beside `configuration.nix`. For
example, `infra/samba/host.nix` provides discovery for a NATed container.
The host imports that module.

## Artifacts

- Each workload builds a NixOS image: a squashfs for a container and a
  qcow2 for a VM, plus metadata. `infra/config.nix` exposes each system and
  its artifacts as one unit in `_meta.incusUnits`.
- The flake projects these units as `incusConfigurations`. It turns them
  into `var.image_files` for OpenTofu and into the GC roots that `apply`
  creates before planning.
- Generic base images are separate from workload images. The flake builds
  them in `incusBaseImages` for each architecture and kind present in the
  static target list `infra/base-targets.nix`, and passes their paths as
  `var.base_image_files`. OpenTofu creates one `incus_image` per opted-in
  `remote`/`project`/`kind` and sets the project-scoped alias
  `nixos/base/container` or `nixos/base/virtual-machine`. They are
  bootstrap-only and get no Niks3 pin. Current instances still reference
  per-workload images until #146. See
  [`../docs/base-images.md`](../docs/base-images.md).
- The flake also exports `incusBaseSmoke` for manual bootstrap validation on
  disposable instances; the procedure is in
  [`../docs/base-images.md`](../docs/base-images.md).
- `nix run .#eval` evaluates every host, home, and image unit. It does not
  build images or activation closures. CI runs it on pull requests. It is
  not a main-branch gate.
- `publish` builds each workload toplevel and uploads cache misses to the
  signed closure cache. `upgrade` copies and switches a NixOS workload closure
  and polls its healthcheck; see [`../docs/upgrade.md`](../docs/upgrade.md).
  There is no `conformance` app yet. Per-workload images and `var.image_files`
  remain until #146 and the upgrade work land.
- A `flake.lock` merge rebuilds and replaces every workload image. Land it
  as its own PR.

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

Networks, pools, profiles, and restricted-project settings belong to the
host's `virtualisation.incus.preseed`, not to OpenTofu.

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
  tofu validate run on Starship's trusted host runner. tiny1's pools are `dir`,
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
| `destroy` | Removes instances and volumes. |
| `validate` | Runs `tofu validate`. Needs no credentials and builds no closure. |
| `force-unlock` | Releases a stale state lock. |
| `import` | Runs `tofu import` on one resource. |
| `image-roots` | Creates or prunes the image GC roots for the next apply. |
| `eval` | Evaluates every host, home, and image unit. |
| `publish` | Builds workload closures, uploads cache misses, and rotates pins. |
| `upgrade` | Copies and switches one NixOS workload closure, verifies `/run/current-system`, and polls its healthcheck. |

Local runs authenticate with the CI client certificate through `$INCUS_CONF`.
The upgrade script tests run locally with `bash scripts/test-upgrade.sh`.
