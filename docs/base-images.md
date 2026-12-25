# Incus base images

Generic NixOS base images are bootstrap-only. They provide a shell, the Nix
store client, and the Incus integration. They carry no workload, no sshd, no
sops, no `/persist`, no `nixos-rebuild`, and no `switch-to-configuration`.
OpenTofu imports each base image into its target project during apply on
`main` and owns the project-scoped alias.

Existing instances do not consume a new base image until an explicit rebuild.
A base update is a platform event, not a workload rollout.

## Targets and aliases

`platform.baseTargets` in `platform.nix` is the static opt-in list. Each entry
names one `remote`, `project`, and `kind` (`container` or `virtual-machine`):

| Remote | Project | Kinds |
| --- | --- | --- |
| `tiny1` | `lab-default` | `container`, `virtual-machine` |
| `tiny1` | `lab-gpu` | `container` |
| `starship` | `lab-default` | `container` |
| `starship` | `lab-ai` | `container` |

For each target, OpenTofu creates one `incus_image` resource from the flake
output for that host architecture and kind, and sets the alias
`nixos/base/container` or `nixos/base/virtual-machine`. Aliases are
project-scoped, so the same name exists separately in each opted-in project.
Every base resource sets `remote` and `project` explicitly; resource labels are
static (`base-<kind>-<remote>-<project>`).

Adding a project to the list adds its own base image and alias. The project
must also already be preseeded on that remote in the host preseed
(`hosts/nixos/tiny1/services/incus.nix` or `hosts/nixos/starship/incus.nix`);
a target here does not create the project. Deploy the host manually after
preseed changes; CI applies workloads only. Removing a target removes that
project's base image resource and alias.

A generated NixOS instance (`workloads.<name>` with `runtime =
"nixos-container"` or `"nixos-vm"`) references the matching alias
`nixos/base/<kind>` and depends on the base
`incus_image` resource through the exported `incusBaseImageResources` map.
Keyed by `<remote>/<project>/<kind>`, the map returns the `incus_image` resource
address, so the dependency is explicit.

The instance's remote, project, and kind must appear as a target in
`platform.baseTargets` (`platform.nix`). `workloads/validate.nix` rejects a
generated instance whose target is missing.

## Lifecycle and promotion

The base image definitions live in `modules/nixos/incus-base/`. The flake
builds one image per host architecture and kind in `incusBaseImages` and
supplies their paths through `var.base_image_files`. `apply` uploads the image
to each opted-in project and points the alias at it.

To promote a rebuilt base, merge the change to `main` and let CI apply. There
is no separate publisher, aliases update through the same OpenTofu root as
instances, and there is no Niks3 pin for base images: they are not workload
closures. OpenTofu replaces the `incus_image` resource in place and deletes
the old image when the alias moves. If an apply replaces the base while
instances are running, those instances keep their old image until an operator
rebuilds them.

Rollback is revert the commit and apply. OpenTofu replaces the image resource
back to the previous base and repoints the alias; instances again keep their
current image until rebuilt.

Base images carry the Nix store client because bootstrap needs it before any
workload closure is imported. Workload closures also carry Nix in their active
system closure, so `/nix/var/nix/profiles/system` is the client's GC root after
the first switch. No fixed-path client or separate base profile is needed.

## Manual validation

Run this in `lab-default` on `tiny1` after apply has created both aliases. It
uses throwaway empty instances with no volumes, no workload services, and no
Caddy routes. It needs operator Incus access; do not use workload instances.

The smoke closures add a marker at `/etc/incus-base-smoke` and enable
`switch-to-configuration`. Build them on the operator host:

```bash
smoke_container="$(nix build --no-link --print-out-paths \
  .#incusBaseSmoke.x86_64-linux.container)"
smoke_vm="$(nix build --no-link --print-out-paths \
  .#incusBaseSmoke.x86_64-linux.virtual-machine)"
```

### Container

Create the instance from the alias:

```bash
incus launch --project lab-default \
  tiny1:nixos/base/container tiny1:base-smoke-container
```

Import the smoke closure with the active system's Nix, set the system profile,
and switch:

```bash
nix-store -qR "$smoke_container" | xargs nix-store --export |
  incus exec --project lab-default tiny1:base-smoke-container -- \
    /run/current-system/sw/bin/nix-store --import

incus exec --project lab-default tiny1:base-smoke-container -- \
  /run/current-system/sw/bin/nix-env \
  --profile /nix/var/nix/profiles/system --set "$smoke_container"

incus exec --project lab-default tiny1:base-smoke-container -- \
  "$smoke_container/bin/switch-to-configuration" switch
```

Check the marker and that the new system provides Nix from
`/run/current-system/sw/bin`:

```bash
incus exec --project lab-default tiny1:base-smoke-container -- \
  sh -c '
    set -eu
    grep -Fx "incus base smoke" /etc/incus-base-smoke
    test "$(readlink -f /run/current-system)" = "$1"
    for cmd in nix nix-store nix-env; do
      test -x "/run/current-system/sw/bin/$cmd"
      "/run/current-system/sw/bin/$cmd" --version
    done
  ' sh "$smoke_container"
```

Expected marker: `incus base smoke`, followed by three version lines. Delete
the instance with `incus delete --force --project lab-default
tiny1:base-smoke-container`.

### Virtual machine

Create the VM from the alias:

```bash
incus launch --vm --project lab-default \
  tiny1:nixos/base/virtual-machine tiny1:base-smoke-vm
```

Import the VM smoke closure, set the profile, and switch:

```bash
nix-store -qR "$smoke_vm" | xargs nix-store --export |
  incus exec --project lab-default tiny1:base-smoke-vm -- \
    /run/current-system/sw/bin/nix-store --import

incus exec --project lab-default tiny1:base-smoke-vm -- \
  /run/current-system/sw/bin/nix-env \
  --profile /nix/var/nix/profiles/system --set "$smoke_vm"

incus exec --project lab-default tiny1:base-smoke-vm -- \
  "$smoke_vm/bin/switch-to-configuration" switch
```

Check the marker, toplevel, and Nix commands, then restart the VM and repeat
the same check. The toplevel must be the same `$smoke_vm` path after reboot:

```bash
check_vm() {
  incus exec --project lab-default tiny1:base-smoke-vm -- \
    sh -c '
      set -eu
      grep -Fx "incus base smoke" /etc/incus-base-smoke
      test "$(readlink -f /run/current-system)" = "$1"
      for cmd in nix nix-store nix-env; do
        test -x "/run/current-system/sw/bin/$cmd"
        "/run/current-system/sw/bin/$cmd" --version
      done
    ' sh "$smoke_vm"
}

check_vm
incus restart --project lab-default tiny1:base-smoke-vm
check_vm
```

Expected marker on both checks: `incus base smoke`, the same toplevel path,
and three version lines. Delete the VM with `incus delete --force --project
lab-default tiny1:base-smoke-vm`.
