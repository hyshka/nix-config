# Incus workloads

One directory per workload. Terranix renders these modules into OpenTofu JSON.
OpenTofu owns instances, volumes, devices, and ingress wiring; it does not own
workload artifacts.

Target model: [`../docs/end-state.md`](../docs/end-state.md). This file
describes the tree; where the two differ, the doc is the target.

## A workload

`infra/<name>/default.nix` sets `nixosImages.<name>`; `infra/config.nix`
exposes `incusConfigurations.<name>` for the closure build and generates the
`incus_instance`. Anything the generator does not cover (storage volumes, extra
devices, OCI images) is a plain `resource` block in the same file and merges
with the generated config.

| Field | Values |
| --- | --- |
| `kind` | `container` (default) or `virtual-machine` |
| `remote` | `tiny1` (default) or `starship` |
| `project` | `lab-default` (default) or `lab-gpu` |
| `sourceFile` | skip the NixOS image, use the given image |
| `ports` | host firewall entries for services this workload publishes |

A `ports` entry sets `port` and `protocol` (`tcp` by default), plus optional
`interfaces` (default all interfaces). Incus `proxy` devices are not generated:
define them explicitly in `resource.incus_instance.<name>.device`.

A workload that needs host-side services, such as discovery for a NATed
container, keeps that module beside `configuration.nix` (for example
`infra/samba/host.nix`) and the host imports it.

Instances reference the generic base alias for their kind. A closure change is
an empty tofu plan.

## Artifacts

- Publish builds `incusConfigurations.<name>.config.system.build.toplevel` and
  copies it to a signed cache on `tiny1`.
- `upgrade` copies the closure, sets the system profile, runs
  `switch-to-configuration switch`, and probes health.
- There are no per-workload `incus_image` resources, no `var.image_files`, and
  no `image-roots` app in the target.
- The cache is signed, zstd-compressed, and pruned by an external GC job; it is
  read-only to guests.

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
| `publish` | build closures and copy them to the signed cache |
| `upgrade` | copy, set the profile, switch, probe |
| `conformance` | live check of `/run/current-system` against the flake |
| `plan` | preview changes; CI also plans on pull requests labelled `tofu-plan` |
| `apply` | apply; CI runs this on merge to `main` |
| `destroy` | remove instances and volumes |
| `validate` | `tofu validate`; no credentials, no closure build |
| `import` | `tofu import` one resource |
