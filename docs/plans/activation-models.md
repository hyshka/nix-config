# Activation models

> **Target, not current.** This plan describes the intended end state, not the
> behavior implemented in the tree.

**Decision: Incus-exec closure push for LXC and the VM.** This page is the
record of the paths considered and why the others were rejected. The adopted
design is in [Workload end state](end-state.md).

| Path | Status | Why |
| --- | --- | --- |
| Per-workload images, rebuild-only | Rejected | `dir` has no optimized image volume: full unpack every rebuild, ~12 s/GiB; ~1 GiB import + unpack per workload per revision; hard stop; tofu couples the instance to the image fingerprint, so a bump replaces the fleet and has hit rollout IO errors. CoW + prewarm makes activation ~1.4 s, but prewarm is `init`+`delete`, not an API, and the artifact cost remains. |
| `system.autoUpgrade` | Rejected | Nix, switch, and a git credential in every guest; builds per guest; no tiers, probe, or rollback; breaks the disposable-root and project-cert model. |
| deploy-rs | Rejected | SSH root outside the project certificate; sshd and Nix in every guest. |
| comin | Rejected | In-guest eval/build and a git credential; no probe or rollback; state in the root. |
| Incus-exec closure push | **Adopted** | Same project certificate, no sshd, no git credential, no in-guest build; CI builds once; `nix copy` sends a per-path delta; `switch-to-configuration` keeps the container up; mutable root and a `tiny1` cache accepted. |

## Adopted: Incus-exec closure push

- CI builds `incusConfigurations.<name>.config.system.build.toplevel`.
- Publish copies it to a signed cache; `upgrade` runs `nix copy`, sets
  `/nix/var/nix/profiles/system`, runs `switch-to-configuration switch`, and
  probes health.
- The guest has a store client (`nix`, `nix-store`, `nix-env`) but does not
  evaluate or build the flake.
- The root is mutable; reset is `incus rebuild` of the generic base plus a
  re-push.
- The project certificate is the only Incus credential; `incus exec` is a
  powerful action within the projects, not a wider scope.

Measured on a `btrfs` scratch host with a 270.8 MiB image:

| Check | Image rebuild | Closure push |
| --- | ---: | ---: |
| Update v1→v2 | 4.192 s downtime | 0.191 s copy + 1.455 s switch; 12 paths / 41,064 B |
| Service gap | 4.192 s full stop | 0.273–1.059 s |
| Recovery | 1.443 s warm | 7.204 s with a NAR; ~4.4 s estimated with a cache |
| First install | 0.955 s import + init | 32 paths / 59.2 MB over the base |

The image path is faster at recovery on a CoW pool. The closure path is faster
at the common operation, the update, and its cost does not depend on the pool.

## Rejected: per-workload images

- `incus rebuild` is delete-then-create. `dir` has no image volume and unpacks
  the whole image every time, ~12 s/GiB; `btrfs`/`zfs` unpack once into a
  per-pool image volume and clone afterwards.
- Prewarm is `incus init` + `delete`, a workaround that relies on the image
  volume surviving the instance. It buys nothing on `dir` and is not a
  supported verb.
- The artifact is a ~1 GiB import and unpack per workload per revision, even
  with a CoW pool. The clone is only the last step.
- `infra/config.nix` sets `incus_instance.image` to the image fingerprint, so
  an image change replaces every instance. That is the current fleet
  destroy/create, and it has hit rollout IO errors.

## Rejected: `system.autoUpgrade`

- Needs `nix.enable`, `system.switch.enable`, and a git credential in every
  guest; builds on the serving node.
- No tiers, no application probe, no rollback.
- Mutates the root and moves artifact selection out of the flake.
- Has no OCI path.

## Rejected: deploy-rs

- Adds an SSH root key outside the project-scoped certificate.
- Needs sshd, a remote Nix store, and switch in every guest.
- Rollback confirms SSH reachability, not application health.

## Rejected: comin

- Pulls git and builds in every guest; needs a git credential and a state
  directory in the disposable root.
- No automatic rollback and no application probe.
- A branch push, not a merge, becomes the rollout trigger.

## Not revisited

Reopen only for: in-place patching without an artifact (contradicts E3), a
zero-downtime requirement (needs spare capacity), an air-gapped fleet that must
pull per node (comin becomes arguable), bare-metal NixOS hosts that own their
root (deploy-rs or comin), or a first-class Incus prewarm plus a CoW fleet
(images become arguable).
