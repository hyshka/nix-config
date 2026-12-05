# Incus workloads

One directory per workload. Terranix renders these modules into OpenTofu JSON.
OpenTofu owns instances, volumes, devices, and ingress wiring; it does not own
workload artifacts.

Target model: [`../docs/plans/end-state.md`](../docs/plans/end-state.md). That
document describes the intended shape; this file describes the current tree.

## A workload

`infra/<name>/default.nix` sets `nixosImages.<name>`; `infra/config.nix`
generates the workload's `incus_image` and `incus_instance`. Anything the
generator does not cover (storage volumes, extra devices) is a plain `resource`
block in the same file and merges with the generated config.

| Field | Values |
| --- | --- |
| `configuration` | NixOS module for the workload |
| `kind` | `container` (default) or `virtual-machine` |
| `remote` | `tiny1` (default) or `starship` |
| `project` | `lab-default` (default) or `lab-gpu` |
| `ports` | host firewall entries for services this workload publishes |

A `ports` entry sets `port` and `protocol` (`tcp` by default), plus optional
`interfaces` (default all interfaces). Incus `proxy` devices are not generated:
define them explicitly in `resource.incus_instance.<name>.device`.

A workload that needs host-side services, such as discovery for a NATed
container, keeps that module beside `configuration.nix` (for example
`infra/samba/host.nix`) and the host imports it.

## Artifacts

- Each workload builds a NixOS image: a squashfs for a container, a qcow2 for a
  VM, plus metadata. `infra/config.nix` exposes each system and its artifacts as
  one unit in `_meta.incusUnits`.
- The flake projects that map as `incusConfigurations` and turns it into
  `var.image_files` for OpenTofu and into the GC roots that `apply` creates
  before planning.
- `nix run .#eval` evaluates every host, home, and image unit without building
  images or activation closures. CI runs it on pull requests; it is not a
  main-branch gate.
- There are no `publish`, `upgrade`, or `conformance` apps; per-workload images
  are still the artifact path.

## State

- App state: `incus_storage_volume` on the `default` pool, mounted at
  `/persist` or the app's data path. Set `security.shifted = "true"` and
  `lifecycle.prevent_destroy = true`.
- Shared media: host bind from `/mnt/storage`, because several workloads read
  the same tree. Bulk media stays on the bind for now; moving it into a volume
  is an open option, not a settled decision.

Platform resources (networks, pools, profiles, restricted-project settings)
belong to the host's `virtualisation.incus.preseed`, not to OpenTofu.

## Commands

| App | Does |
| --- | --- |
| `plan` | preview changes; CI also plans on pull requests labelled `tofu-plan` |
| `apply` | apply; CI runs this on merge to `main` |
| `destroy` | remove instances and volumes |
| `validate` | `tofu validate`; no credentials, no closure build |
| `force-unlock` | release a stale state lock |
| `import` | `tofu import` one resource |
| `image-roots` | create or prune the image GC roots for the next apply |
| `eval` | evaluate every host, home, and image unit |
