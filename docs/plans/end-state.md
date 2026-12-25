# Workload end state

> **Target, not current.** This plan describes the intended end state, not the
> behavior implemented in the tree.

This document defines the target for Incus workloads. It covers what "done"
means, the invariant each workload must satisfy, the check that reports the
gap, and the deliberate exemptions.

The tree still differs from this target. `AGENTS.md`,
[../workloads.md](../workloads.md), and
[../../workloads/README.md](../../workloads/README.md) describe the current
tree and point here. The known gaps below list what is left.

Revised 2026-11 after review. Activation revised 2026-11-30 to the Incus-exec
closure push. The rejected paths and the experiment results are in
[Activation models](activation-models.md).

## Status

Most decisions are settled. The tree still differs from this target as listed
under Known gaps.

| Part | State |
| --- | --- |
| Threat model | agreed: app isolation; host and CI trusted; disk theft low |
| Invariants and exemptions | agreed |
| Secret model | agreed: sops-in-guest, one key per workload |
| Activation | agreed: Incus-exec closure push; one base per kind; `switch-to-configuration`; no converge |
| Artifacts | agreed: generic base image + content-addressed closures in a signed cache; OCI by digest |
| Cache | agreed: signed, zstd, GC'd, on `tiny1`; numbered workload pins; `tiny1` dependency accepted |
| Snapshots | removed; migrations must be backward-compatible or fix-forward |
| PR gate | agreed: credentialless lint, shell tests, eval, tofu validate, and explicit checks; no workload closure build |
| Identity bootstrap and recovery | bootstrap implemented; restore drill not |
| `nix run .#conformance` | manual done check, not a regression test |

## Settled questions

The earlier open questions are resolved:

- Direct `incus exec` survives closure switches; `upgrade` is validated in
  [../upgrade.md](../upgrade.md).
- Schema-changing workloads stay backward-compatible for one release or fix
  forward; recovery is an operator revert in git or fix-forward.
- OCI ciphertext rotation is the operator manual runbook in
  [workloads.md](../workloads.md); CI holds no sops key.

## Threat model

The primary threat is application compromise. A shell or process inside one
workload must not read another workload's secrets or data.

Host root is trusted. It can enter namespaces, read key volumes, and decrypt.
CI is trusted: one operator, private repository, host runners split by
credential class. Disk theft is low priority.

The project certificate is scoped to limit accidents. It is not a security
boundary against CI. A project certificate can attach any volume in its
projects. E1 protects against a workload shell, not against the certificate.

The guest has a Nix **store client** (`nix`, `nix-store`, `nix-env`). It imports
and activates a closure. It does not evaluate or build the flake. CI remains
the only builder. `incus exec` runs as guest root. The project certificate can
already attach volumes and rebuild in its projects, so this does not widen the
project scope. It is still a powerful action.

## Basis

The activation comparison measured on a `btrfs` scratch host with a 270.8 MiB
image and a trivial probe workload:

- **Update:** image 4.192 s downtime from stop, rebuild, and start. Closure:
  0.191 s copy plus 1.455 s switch for 12 paths and 41,064 B compressed.
- **Service gap:** closure 0.273–1.059 s where measured. The image path is a
  full stop.
- **Recovery:** image 1.443 s warm on `btrfs`. Closure 7.204 s with a NAR, or
  about 4.4 s estimated with a cache.
- **Storage:** `dir` covers 15 of 17 workloads. It has no optimized image
  volume and unpacks the full image on every rebuild, about 12 s/GiB. `btrfs`
  and `zfs` clone a per-pool image volume, but prewarm is `incus init` plus
  `delete`, a workaround.
- **Artifact:** the image path imports and unpacks about 1 GiB per workload
  per revision. The closure path sends a per-path delta. The closure path is
  storage-independent.

The image path is faster at recovery on a CoW pool. The closure path is faster
at the common operation, the update, and its cost does not depend on the pool.
See [Activation models](activation-models.md).

## Model

Split the system by **foundation versus lifecycle**, and by **data versus
compute**. Do not split it by mutable versus immutable.

- OpenTofu (`tofu`) owns long-lived resources: instances, custom volumes,
  devices, ingress wiring, and the base image resources and aliases.
- The root is mutable and regenerable: a generic base plus a content-addressed
  closure. `/nix` is not durable. A reset re-pushes the closure.
- Secrets are ciphertext in the closure built from git. `sops-nix` decrypts
  payloads into the guest's tmpfs. The age private key is plaintext at rest on
  its own volume. That is accepted.
- One verb, `upgrade`, changes the running system. It copies the closure, sets
  the system profile, runs `switch-to-configuration switch`, and probes. Apply
  provisions. Publish builds closures. Reset is `incus rebuild <base-alias>`
  plus `upgrade`.
- Platform preseed is a separate deploy. Workload apply must not depend on a
  new host profile.
- OCI images are pinned by digest and updated by Renovate. OCI instances keep
  their configured image with no `ignore_changes`, so a digest bump replaces
  the instance through tofu. `incus rebuild` is manual recovery only.

This fleet is stateful, with one instance per service and no spare capacity.
The model is **in-place switch with an accepted service gap**. It makes no
zero-downtime claim. `switch-to-configuration` restarts changed units. It is
not a transaction. The health probe stops activation on failure; there is no
automatic rollback, so the operator reverts or fixes forward in git and the
next main-branch run performs the change.

### Layers

| Layer | Owner | Contents | Lifetime |
| --- | --- | --- | --- |
| Host bootstrap and platform | NixOS host config | Incus enablement, pools, networks, profiles, restricted projects, CI certificate trust | Host generation |
| Workload foundation | OpenTofu | Instances, custom volumes, devices, ingress wiring, base image resources and aliases | Long-lived |
| Base artifact | OpenTofu from flake output | One generic base per kind: shell, Nix store client, Incus integration, no workload | Replaceable, rare |
| Workload artifact | CI publisher | Content-addressed closure in a signed cache | Per revision |
| Activation | `upgrade` and CI | Copy, set profile, `switch-to-configuration`, probe | Per change |
| Recovery | Operator/CI | `incus rebuild` the base, re-push the closure, switch | Disaster/rebase |

## Invariants

`must` marks the end state. `should` marks tracked debt and may be exempt.

### Data and identity

**E1 (must). Per-workload identity, no shared key.**
Every secret-bearing workload has its own age identity on its own volume. No
other workload shell can read it. No key is shared between workloads. No
shared key is bind-mounted from the host. `sops-nix` decrypts payloads into the
guest's tmpfs. The private key is plaintext at rest on the workload volume.
This is accepted. The project certificate can attach volumes in its projects.
That is trusted CI, not application isolation.

**E2 (must). Durable state is declared, never implicit.**
Every path that survives a root replacement is a custom volume or a declared
host bind. `/mnt/storage` is a host bind today. Whether it moves to Incus
volumes is open. The allowed bind roots are `/mnt/storage/mediacenter`,
`/mnt/storage/hyshka`, and `/mnt/storage/immich`. Every volume sets
`lifecycle.prevent_destroy` and has a decommission change that removes guard
and volume together. Pin uid and gid where durable data exists. Shifted volumes
store raw container ids on disk, so guest root appears as host uid `0` and an
app uid keeps its numeric id. Keep those ids stable across rebuild, recreate,
and restore.

### Activation

**E3 (must). The root is regenerable and activation never touches tofu.**
A base rebuild or a closure switch never touches tofu. Name, devices, volumes,
network identity, and the idmap survive. The instance references a stable base
alias, never a fingerprint. Tofu declares no NixOS artifact revision, so a
workload change produces an empty plan. `/nix` is not durable. It is rebuilt
from the closure. Durable state is only what E2 declares. OCI instances carry a
pinned digest managed by tofu, and a digest change replaces the instance. There
are no provider provisioners, no boot-time key generation, and no state edits
during an update.

**E4 (must). One activation verb, explicit activation.**
`nix run .#upgrade -- <name>` is the only path that changes the running system.
It copies the closure, sets `/nix/var/nix/profiles/system`, runs
`switch-to-configuration switch`, and probes a declared health signal. A guest
already on the expected toplevel skips copy, profile set, and switch but still
probes its healthcheck. Run it deliberately, one workload at a time, with leaf
workloads before ingress. There is no automatic rollback. A failed probe stops
its tier, and the operator reverts or fixes forward in git; the next main run
performs the change. Reset is `incus rebuild <base-alias>` plus `upgrade`, not
a second activation verb. There are no Incus snapshots. A workload that changes
schema must stay backward-compatible for one release or fix forward under the
migration policy. Secrets rotate through a new closure. OCI ciphertext rotates
on its volume. No converge path exists. That includes `nixos-rebuild`,
`autoUpgrade`, and comin.

### Foundation and topology

**E5 (must). Long-lived resources live in the root that matches their
credential.**
Platform is host preseed or a dedicated platform root applied with an admin
credential. Workload stacks contain no platform resources and hold no admin
credential. CI uses one project-scoped certificate. That certificate is
trusted, not a boundary. Proxy devices and lab-ai char devices are
trusted-certificate capabilities. Static assertions and review constrain them.

**E6 (should). One ingress per host, declared in Nix.**
Declare routes in the Caddy workload's Nix config, not during activation. A
route change rebuilds Caddy and restarts it. That is accepted and low
frequency. Put workload metadata in a plain attrset that Caddy can import
without the workload closure. Then a workload change does not change Caddy's
closure. Do not commit a second generated manifest. Caddy on each host reaches
workloads over the local bridge. HTTP workloads publish no host ports. Non-HTTP
protocols are declared exceptions. Health checks are observability. They do not
drain a single upstream. `upgrade` owns the probe that gates activation; a
failed probe stops its tier. `starship` needs an ingress workload. The same
wildcard name covers both hosts. Each Caddy issues and stores its own
certificate.

**E7 (should). One credential set until there is a reason to split.**
Use one tofu root, one state key, and one restricted certificate trusted on both
hosts. Runner instances are split by credential class (`validate`, `tofu`,
`publish`, `upgrade`) so each job class holds only its credentials. Full details
and split triggers are in
[Credentials and project restrictions](#credentials-and-project-restrictions)
and [../ci-runners.md](../ci-runners.md).

### Artifacts

**E8 (must). Publish owns workload closures; tofu declares none.**
Publish builds `incusConfigurations.<name>.config.system.build.toplevel`, copies
it to the signed cache, and logs the workload name, toplevel, git revision, and
built or cached status to the job log; it keeps no persistent record. Tofu
declares no per-workload `incus_image`, no per-workload image-file map (only
`var.base_image_files` for the generic base artifacts), and no NixOS
artifact revision. Apply builds no workload closure and never realizes one; it
still builds the generic base artifacts from the flake. The generic base image
is a platform artifact. OpenTofu manages its `incus_image` and stable alias
from the static opt-in list, and base images get no Niks3 pin. OCI images stay
in the upstream registry, pinned by digest. They are not built or published by
this pipeline. Tofu declares the digest and replaces the OCI instance when it
changes.

### Secrets in artifacts

**E9 (must). No sops payload plaintext in declarative artifacts.**
Git, tofu state, plans, closures, and instance config carry ciphertext or key
names only. Non-secret environment is allowed. CI holds no sops key and never
decrypts. Runtime keys, runtime reads by the workload's own root, runtime reads
by host root, and plaintext that an application writes to its own volume are
outside this invariant.

### OCI secret volumes

**E10 (must, only where used). OCI guest-decrypt, no CI decryption.**
An OCI app that needs secrets gets ciphertext and its own private key on a
volume, mounted read-only except for the settled `ntfy` writable-`/persist`
exception recorded in Exemptions. Prefer a pinned static `sops` binary on a
per-project read-only tools volume on each host and `sops exec-file` or
`sops exec-env`. The tools volume also carries static busybox `sh` for
shell-less images; mount it where `/bin/sh` resolves, `/usr/bin` when `/bin`
symlinks there. Put the argv in the `oci.entrypoint` string, for example
`/tools/sops exec-file --filename /run/app.conf /secrets/app.yaml /usr/bin/app`.
Use a custom wrapper only when `sops exec-file` or `sops exec-env` cannot
express the secret layout. A pinned derived image is the fallback only when the
argv cannot be declared. That fallback is a full image artifact per app and
tag, so avoid it. Use one secret format: sops, the same as NixOS, so there is
one decryptor. Bootstrap order is volume apply, key push, then instance create
or rebuild. The secret volume is attached to one instance. The tools volume is
shared read-only and holds no secrets. Use per-instance idmap, no snapshots, no
sops payload plaintext at rest, no CI decryption, and no token bootstrap. Host
LUKS is optional. Use this only when the app cannot run as a NixOS container.
Otherwise it stays NixOS and uses sops-nix.

`readonly=true` is integrity, not confidentiality. With
`security.nesting = true` the guest has `CAP_SYS_ADMIN` in its namespace, so
read-only is intent, not a boundary. OCI instances that mount a secret volume
set nesting off. NixOS workloads with nested runtimes are separate. Their
nested containers must receive secrets as files, not podman environment
values.

## Secret model

### Decision

Three options were considered:

- **Shared sops key in-guest, current state.** One key decrypts every workload
  that can reach another's ciphertext. Rejected as the target and kept only as
  debt.
- **Plaintext secret volume materialized by CI, an earlier draft.** Rejected.
  It puts plaintext on the host, makes LUKS a boot dependency, and moves
  decryption into CI. It adds a sync step, manifest, renderer, hash markers,
  and a stop-window on every rotation. It also needs a second writer for OCI.
- **One sops recipient per workload, decrypt in-guest.** Chosen. Ciphertext is
  in the workload closure built from git. The private key lives on the
  workload's own volume. `sops-nix` keeps templates, permissions, and binary
  payloads. CI never decrypts. Rotation is a new closure and an `upgrade`. The
  fleet already does this.

The chosen model costs a one-time identity bootstrap per workload. It also
makes NixOS secret rotation ride the publish pipeline. A NixOS secret-only
change touches no tofu plan because tofu never sees the ciphertext. It changes
one closure and one `upgrade`.

### Delivery in NixOS containers and VMs

- `sops-nix` decrypts at activation into `/run/secrets`, which is tmpfs.
- The age identity lives on the workload's own `/persist` volume at
  `/persist/etc/sops/age.key`. A workload without one gets a `<name>-persist`
  volume first. The path is the same everywhere.
- The file is mode `0400` on a writable volume.
- Do not use the SSH host key. Workloads run no sshd, and rotating SSH must not
  break decryption. The VM reads the same path. `/persist` is in its initrd.
- The encrypted sops file is in the workload closure, built from git.

### Delivery in OCI

OCI has no sops agent, so it is **secret-free by default**. An OCI app that
needs secrets follows E10. Generate and push the key locally, exactly as for
NixOS. CI never sees it. Because `oci.entrypoint` replaces the image entrypoint
and command, the entrypoint string carries the decryptor and the original argv.
`byparr` holds no secrets and is the current example.

OCI rotation is not a closure rebuild. The operator updates the ciphertext on
the secret volume and restarts the app; see the manual runbook in
[workloads.md](../workloads.md). CI holds no sops key.

### Identity bootstrap

Generate the key **outside CI**:

1. `age-keygen` creates the keypair on the operator workstation.
2. Attach the workload's `/persist` volume. The workloads without one get it in
   a single prep merge. The volume and device are hot-added, so no image
   changes.
3. Push the private key into the workload's `<name>-persist` custom volume at
   volume root `/etc/sops/age.key` (the guest sees
   `/persist/etc/sops/age.key`) with
   `incus storage volume file push --mode 0400 --uid <oci.uid> --gid <oci.gid>`
   and the volume push operands shown in [workloads.md](../workloads.md). The
   volume API works even when the guest
   mounts `/persist` read-only. A shifted volume stores raw container ids, so
   the volume API takes the same ids; root workloads use `0 0 400`,
   `pinchflat` uses `998 13000 400`, and `immich-kiosk` uses
   `65532 65532 400`. Verify by pulling the volume file
   back or checking the app rather than relying on guest `stat` (distroless
   images lack it). The operator holds Incus access. CI is not involved.
4. Commit the age recipient, the re-encrypted sops files, and the key path in
   one merge. The private key never enters git, tofu state, or CI. The flip
   must not land before the key is on the volume.

The workload can then be created or rebuilt and reads the key at activation.
There is no boot-time keygen. Onboarding is one prep merge for the volume, an
operator keygen, then one flip merge per workload. CI sees only the public
recipient already in `.sops.yaml`.

`apply` does not inspect volume contents and does not fail when the key is
absent. The first boot may be degraded until the key is pushed. `upgrade`'s
health probe catches the condition.

### Rotation

For NixOS, change the sops file, publish, and run `upgrade`. Rotation rides the
publish pipeline. For OCI, update the ciphertext on the secret volume and
restart the app. CI never holds a sops key in either path.

### Recovery

The persist volumes are custom volumes and hold the identity. Restic covers the
`default` pool on `tiny1` and the `ai` and `openchamber` volumes on `starship`.
The restore drill must restore one key volume, decrypt that workload's sops
file, and start the workload. If both the volume and restic are lost, re-key and
re-encrypt. That is accepted.

### Trust boundary

- **Application compromise**, the common case. A workload shell must not read
  another workload's secrets. The per-workload key and its volume limit damage
  to one workload. This is what E1 buys.
- **Host root.** Trusted. It can enter a namespace, read `/run/secrets` and the
  VM's tmpfs, read every key volume, and decrypt. That is break-glass and
  recovery. The claim is "no sops payload plaintext at rest on the host", not
  "no plaintext on the host".
- **CI.** Trusted. The project certificate can mutate its projects. Repository
  access is the trust boundary.
- **Disk theft.** Low priority. The host SSH key is plaintext on the root disk
  and decrypts host sops files. Per-workload keys on volumes add no exposure
  beyond that.

Accepted: host root, trusted CI, and disk theft. The operator's workstation age
key is used locally for `identity` and rotation commits.

### Disk encryption (optional)

LUKS is optional and out of scope for the secret model. If you adopt it, scope
it to the pool that holds identity and application volumes. Do not assume
`/var/lib/incus` is the only data path. Back up the header with
`cryptsetup luksHeaderBackup`. Use PCR 7 or a signed TPM policy. PCR 11 is not
measured on `tiny1` with systemd-boot. It changes every generation on `starship`
with lanzaboote, so it cannot be the unattended-boot policy. Do not make
unattended boot depend on a recovery key.

## Activation and artifacts

### Base image

One generic base per kind (`container`, `virtual-machine`) per architecture. It
contains a shell, the Nix store client (`nix`, `nix-store`, `nix-env`), the
Incus integration, and no workload. No sshd, no `nixos-rebuild`, no switch
binary, no sops, and no `/persist`. Workload closures carry Nix too, so the
active system profile at `/nix/var/nix/profiles/system` is the client's GC
root after the first switch. The base needs no fixed-path client and no second
profile.

OpenTofu owns one `incus_image` per opted-in remote, project, and kind from
the static list in `platform.baseTargets` (`platform.nix`), and sets the
project-scoped alias `nixos/base/<kind>`. The base is bootstrap-only: apply
replaces the image and alias, running instances keep their old base until an
explicit rebuild, and
the old image is deleted on replacement. Rollback is revert and apply. Base
images are not workload closures and get no Niks3 pin. See
[Base images](../base-images.md).

### Closure output

`incusConfigurations.<name>.config.system.build.toplevel`. The toplevel is
content-addressed, so `conformance` can compare it exactly.

### Publish

Publish runs as a job in the single deploy workflow on pushes to `main` and
`workflow_dispatch` from `main`, after apply. It builds the toplevel from the
flake, copies cache misses to the signed cache, skips the build and upload on
cache hits, rotates the numbered pins, and logs the toplevel and git revision
to the job log only. Upgrade does not touch cache pins. Publish uses the Niks3
write token from the runner credential, not a project certificate. The cache is
read-only to guests. Retention is N numbered workload closures per workload
(`CACHE_RETENTION_N`, default 3); base images are not in Niks3 and have no pin.
See [../cache.md](../cache.md). Publish creates no per-workload images, no
aliases, and no `user.artifact.rev`.

### Transport and activation

1. CI builds the toplevel from the merged revision.
2. Publish copies it to the cache.
3. `upgrade` checks `/run/current-system`. If it already equals the target,
   copy, profile set, and switch are skipped and activation proceeds to the
   health probe.
4. `upgrade` makes it available: `nix copy --from <cache> <toplevel>`.
5. Set the profile:
   `nix-env --profile /nix/var/nix/profiles/system --set <toplevel>`.
6. Run `<toplevel>/bin/switch-to-configuration switch`.
7. Probe `/run/current-system/sw/bin/healthcheck`.
8. On success, report the live toplevel. On failure, stop the command; the
   operator reverts or fixes forward in git, and the next main run performs
   the change.

`switch-to-configuration` does not set the profile. Step 5 is explicit. It is
not a transaction. A failed switch can leave the running system mixed and the
profile pointing at the new generation. There is no automatic rollback; the
operator inspects the guest, then reverts or fixes forward in git.

### Failure behavior

- **Import fails:** the old system runs. Retry after fixing the artifact or
  cache.
- **Switch fails part-way:** the running system may be mixed and the profile
  may point at the new generation. Inspect the guest, rerun `upgrade`, or fix
  forward. There is no automatic rollback.
- **Health fails:** stop the tier. Inspect the guest and logs, then revert the
  change in git or fix forward. The next main run performs the change. There
  is no automatic rollback or data rollback.
- **Base rebuild:** `/nix` and generations are gone. Re-push the desired closure
  and switch. Volumes survive.
- **Cache unavailable:** no new activation. The running system stays. Rebuild
  from the recorded git revision.

### Recovery

1. `incus rebuild <base-alias> <name>` restores the generic base. Instance
   config, devices, volumes, and idmap stay.
2. `upgrade` checks whether the guest already runs the desired closure; if not,
   it copies the closure and switches. It probes health either way.
3. Verify the data and key volumes.

### OCI

Pin OCI images by digest and let Renovate bump the digest. Use a Renovate regex
manager with the Docker datasource and `currentDigest`. A tag is optional. Do
not use `latest` or a mutable tag.

`incus rebuild` accepts an OCI digest source directly. Tested on `tiny1` with
Incus 7.6 client and 7.7 server on a stopped scratch OCI instance with no
snapshots:

    incus rebuild 'oci-github:<repo>:<tag>@sha256:<digest>' <instance>

The image comes first, then the instance. The rebuild succeeded and replaced
the scratch image while keeping its config. Import-then-rebuild is not needed.

Digest bumps use tofu replacement by design: OCI instances keep their
configured `incus_instance.image` with no `ignore_changes`, so a digest change
replaces the instance. Accept the destroy/create downtime; volumes survive.
The tested `incus rebuild` command is a manual recovery option, not an
`upgrade` verb.

### Activation on main

Activation is CD. A merge that changes a workload publishes closures, then
one `upgrade` job on `main` loops the ordered tiers: `default`, then
`critical` (`caddy` and `forgejo` today). `tier = "critical"` on a NixOS
workload opts it into the critical tier; null or `default` means `default`.
Name order inside a tier is not a dependency order. A workload with
`tier = "hold"` is skipped in both CI tiers; a local
`nix run .#upgrade -- <name>` ignores `hold`.

Each tier loops its workloads through `upgrade-tier` and stops at the first
failure. A workload already on the expected closure skips copy, profile set,
and switch but still has its health checked, so an already-live but unhealthy
workload fails the tier. There is no automatic rollback: a failed probe stops
its tier, and the operator reverts or fixes forward in git so the next main run
performs the change. There is no wave state store.

Every merge to `main`, including docs-only merges, runs the chain. The merge is
the fleet rollout gate. `flake.lock` PRs are hand-merged. `tier = "hold"` is the
per-workload escape hatch for a maintenance window.

`forgejo` currently runs on `tiny1`. Upgrading it can drop runner log
visibility while the job continues. The target moves Forgejo to the `scadrial`
control plane to remove that self-dependency. Until then, accept the visibility
gap. Do not add pipeline machinery for it.

### CI triggers

One workflow, `.forgejo/workflows/deploy.yml`, runs apply, publish, and one
`upgrade` job that loops the activation tiers in order on every push to `main`
and on `workflow_dispatch` from `main`; a dispatch from a non-main ref runs no
jobs. There is no paths filter: every main merge, including docs-only merges,
runs the whole chain. Pull request runs opt in with the `tofu-plan` label and
run `plan -refresh=false` only, never publish or upgrade. `tofu-validate` runs
lint, shell tests, `tofu validate`, `nix eval`,
`nix flake check --no-build`, and explicit checks on every pull request. It is
credentialless and cheap.

### Concurrency

One concurrency group covers the single deploy workflow's apply, publish, and
`upgrade` job; tofu drift shares it. It does not cover an operator running
`nix run .#upgrade` locally. Single-operator discipline is the control. Do not
claim the CI group prevents local races.

### Retention and disk budget

Numbered workload pins are the retention record (`wl-<name>-0` through
`wl-<name>-N-1`, with N from `CACHE_RETENTION_N`, default 3). Base images are
not in Niks3 and carry no pin. Publish does not persist closure sizes or
revisions; the job log is the only record. Cache space and the alert are in
[../cache.md](../cache.md). A full cache fails activation.

### Migrations

There are no Incus snapshots. A schema-changing workload must stay
backward-compatible for one release or fix forward; see
[Settled questions](#settled-questions). There is no automatic rollback or
schema-compatibility selection: recovery is an operator revert in git or
fix-forward, and the next main run performs the change.

## Credentials and project restrictions

### Tofu state and certificates

Use one tofu root and one state key for every workload. Trust one project-scoped
certificate on both hosts. Scope it to the lab projects each host preseed
declares: `lab-default` plus `lab-gpu` on `tiny1` and `lab-ai` on `starship`.
The certificate cannot touch platform resources or another project. That scope
limits accidents. It is not a boundary against trusted CI. VMs live in the same
root and use the same certificate.

Split into per-stack roots and keys only when one of these appears: a second
operator, an untrusted CI consumer, or a measured blast radius. CI runners are
already split by credential class.

`lab-gpu` provides the GPU device allowlist and keeps GPU attachment away from
`lab-default`. That is resource isolation, not domain aesthetics. Keep it while
a GPU workload exists. Merge it only if the device moves and the restriction
stops buying anything. Only `tiny1` preseeded it once `ai` left. An empty
project carries grants for no workload and widens the host certificate for
nothing.

`lab-ai` carries `/dev/kfd` for ROCm and exists only on `starship`. `unix-char`
has no path scoping, a restricted disk source must be a directory, and a bound
device node would still miss the device cgroup allow. The char-device grant
therefore cannot be narrowed below a project. Keep it on one workload.

### Project restrictions

These limit accidental blast radius. The certificate is trusted.

- `restricted.devices.disk.paths` must list the exact bind roots:
  `/mnt/storage/mediacenter`, `/mnt/storage/hyshka`, and
  `/mnt/storage/immich`. Never list `/mnt/storage` itself. When a host has no
  host binds, set `restricted.devices.disk` to `managed` or `block`. `allow`
  with an empty path list allows every path. Move the `storage` pool to a
  snapraid-covered path so a project certificate cannot read it through a media
  bind.
- `restricted.devices.proxy = allow` lets a project certificate create proxy
  devices. Keep it. samba, forgejo SSH, and ingress need proxy devices,
  and workload networking stays in the instance config. `workloads/validate.nix`
  enforces TCP/UDP `listen` and `connect` endpoints, comma-separated single
  listen ports declared in the workload's `ports` with a matching protocol, and
  rejection of `bind=instance` and `unix:`. Host-local listeners follow the
  convention of declaring `interfaces = [ "lo" ]`; validation does not enforce
  that convention. This is a mistake detector, not a boundary. Remove per-app
  proxies as ingress consolidates.
- `restricted.devices.unix-char = allow` on `lab-ai` is required for
  `/dev/kfd`. Incus' physical GPU device passes `/dev/dri`, not `/dev/kfd`. A
  `disk` bind is not an option. A restricted source must be a directory, and
  the device cgroup denies a node mounted that way. Keep the grant on the
  single-workload project, and assert that the only char device is `/dev/kfd`.
- `restricted.containers.lowlevel` stays blocked. `raw.idmap` is validated
  against `restricted.idmap.uid/gid`, so per-workload media gid mapping needs
  `13000` in the allowlist. Remove host id `0` from both allowlists after the
  root mapping is gone. If lowlevel is ever allowed, `raw.idmap` skips the
  allowlist check entirely.
- `restricted.snapshots` stays at its default, `block`. There are no snapshot
  workflows.

## CI contract

`.forgejo/workflows/deploy.yml` is the single main-branch chain. Every push
to `main`, including docs-only merges, runs apply, then publish, then one
`upgrade` job that loops the `default` and `critical` tiers in order;
`workflow_dispatch` from `main` runs the same chain, and a dispatch from a
non-main ref runs no jobs. PR runs only plan. There is no
`workflow_dispatch.action` input.

| Stage | Runs | Credentials | Failure |
| --- | --- | --- | --- |
| `validate` | every PR | none | Blocks |
| `plan` | PR labelled `tofu-plan` | AWS state keys, `TF_ENCRYPTION`, Incus client certificate/key and remote config; no sops key | Report |
| `apply` | every main merge | AWS state keys, `TF_ENCRYPTION`, Incus client certificate/key and remote config | Stack stops; chain stops |
| `publish` | after apply on main | Niks3 write token only | No pin rotation; no activation |
| `upgrade` | after publish on main | Incus certificate/key, pinned server certificates, remote config only | Tier stops; no automatic rollback |

`validate` runs lint, shell tests, `tofu validate`, `nix eval`, and
`nix flake check --no-build`, then builds the explicit check derivations
(including the base images). It does not build workload closures. A closure
build failure lands on main after merge. That is accepted.

`upgrade` runs on the `upgrade` runner, which holds only Incus access: the
client certificate and key, pinned server certificates, and remote
configuration, with no AWS, S3, encryption, or Niks3 credential. It runs
`upgrade-tier` over `upgradeTiers` in `platform.tiers` order, excluding
`tier = "hold"` workloads, and does not touch cache pins. A failed probe stops
the tier, and the operator reverts or fixes forward in git for the next main
run.

Default PR jobs are credentialless. The opt-in plan job runs PR code with the
`tofu` runner credentials: AWS state keys, `TF_ENCRYPTION`, project
certificate, and Incus client certificate/key. It can mutate `lab-default`,
`lab-gpu`, and `lab-ai`. Repository access is the trust boundary. Use
`-refresh=false`. The provider still configures a remote, so the certificate is
required.

CI never holds a sops key. Runners are split by credential class; split them
further per stack only when a second operator or untrusted contributor appears.

## Conformance checks

`validate` on PRs is the only automated gate. `nix run .#conformance` is a
manual done check, not a regression test. Static rules that can fail before
mutation are Nix assertions and tofu `precondition` blocks. Everything else
needs operator access.

| Where | Access | Checks |
| --- | --- | --- |
| Apply time (tofu/Nix) | CI `validate` | Stack composition; no platform resources; stable base alias; no per-workload `incus_image`; no per-workload image-file map (only `var.base_image_files`); one key per workload; volume guards; uid pins; idmap pinned; proxy shape; lab-ai char device; no nesting on OCI secret volumes. |
| Live | operator or admin | Per-workload key is not shared; key volume attached only to its workload; idmap is stable and not root-to-root; live `/run/current-system` equals the toplevel derived from the flake; base alias exists; certificate negative test. |
| Review | humans | E9. See below. |

E9 is not statically enforceable. A secret can be pasted into any Nix string,
`file.content`, or `environment.*`. The static pass and code review are mistake
detectors. No tool here proves the absence of plaintext.

The live check reads the certificate trust list and inspects across projects.
Run it with operator or admin access, not the CI certificate.

## Exemptions

An exemption is deliberate and long-lived. Debt is a failing check with a due
date. Declare exemptions in the workload module, with a reason and
`removedWhen`. There is no exemption for E9.

| Workload | Invariant | Reason | Removed when |
| --- | --- | --- | --- |
| `samba` | E6 | SMB uses ports 137-139 and 445; the NetBIOS ports are not HTTP | never, unless SMB is dropped |
| `forgejo` | E6 | Git SSH on 2222 is not HTTP. Caddy's layer4 plugin could front one TCP port, but that makes ingress a dependency for git SSH; not adopted | never, unless git SSH moves behind an ingress that owns the port |
| `syncthing` | E6 | Sync uses TCP/UDP 22000, not HTTP; the GUI/API stays on the bridge | never, unless Syncthing is dropped |
| `caddy` | E6 | Owns TCP 80 and 443 by definition | never |
| `openchamber` | E6 | Exposed manually with `tailscale serve` on `starship`; `starship` has no ingress workload | `starship` gets an ingress workload |
| `ntfy` | E10 | `/persist` is mounted writable as a settled exception; no rationale is recorded | not specified |

`/mnt/storage` is a platform-level E2 exception, not a per-workload exemption.
`scadrial` services and host platform resources are out of scope. Nested
runtimes inside a workload are in scope as part of it. Their secrets must be
files, not podman environment values.

## Known gaps

The tree does not match the target yet.

### Security and platform

- Container root is not mapped to host root. The profiles carry no `raw.idmap`
  and no `security.nesting`. The idmap base is fixed at `1000000`.
- Per-instance `raw.idmap` maps only the durable ids: `13000` for the shared
  media gid, the media-arr uids, and bindery's `999`. `immich` maps
  `both 999 999`. Keep every entry inside `restricted.idmap.uid/gid`.
- `security.idmap.isolated` is still settable through the restricted
  certificate. It would move the base on recreate or restore, leaving shifted
  volumes unmapped. Keep it unset. The base mechanism is in
  `docs/decisions.md`.
- The restricted certificate can still add `raw.idmap` inside the allowlist.
  The allowlist and the pinned ids are the control, not the certificate.
- `starship` `lab-default` and `lab-ai` use `managed`. Keep them there while
  they have no host binds. Never leave `allow` with an empty path list, which
  allows every host path.
- The `tiny1` `storage` pool is still at `/mnt/storage/incus`. Move it to a
  snapraid-covered path so a project certificate cannot read it through a
  media bind.
- Preseed merges project config and never revokes a key. A restriction removed
  from `hosts/nixos/*/incus.nix` stays live until someone unsets it or deletes
  the project.
- The three new `validate`, `publish`, and `upgrade` runner registrations,
  tokens, and UUIDs are operator prerequisites; `tofu` keeps its existing UUID
  with label `tofu:host`. See [`../ci-runners.md`](../ci-runners.md).

### Artifacts and activation

- Apply builds generic base artifacts from the flake and no workload closure;
  it still builds the static `sops` tools binary. Publish builds workload
  closures, uploads cache misses to the signed cache, and rotates the numbered
  pins. `incusConfigurations` contains only closure workloads.
- The uniform `healthcheck` scaffold exists (`system.healthcheck.command`
  installs `sw/bin/healthcheck` at the fixed path), and `upgrade` implements
  forward-only activation: cache-only copy, profile set,
  `switch-to-configuration switch`, `/run/current-system` verification, and
  host polling of the healthcheck. An already-live guest skips copy, profile
  set, and switch but still runs the healthcheck. Each NixOS workload declares
  a local single-shot healthcheck. CI runs one `upgrade` job that loops
  `upgrade-tier` over `upgradeTiers` in `platform.tiers` order;
  `tier = "hold"` workloads are excluded. There is no automatic rollback: a
  failed probe stops the tier, and recovery is an operator revert in git or
  fix-forward. `upgrade` does not touch cache pins. See
  [`../upgrade.md`](../upgrade.md).
- The cache is configured with Niks3, signing, numbered pins, and GC. Host and
  guest pull, zstd storage, signatures, and unsigned rejection are verified.
  The running guests still predate the cache client config and were tested with
  explicit trust options; new closures carry it. Retention and the space alert
  are in `docs/cache.md`.
- OCI workloads use the typed `workloads.<name>` contract with
  `runtime = "oci"`. `byparr`, `silverbullet`, `decluttarr`, `homepage`,
  `immich-kiosk`, `bindery`, `pinchflat`, and `ntfy` are the OCI workloads.
  Images are tag- or digest-pinned; `pinchflat` is digest-only.
- `incus rebuild` accepts an OCI digest source directly (tested on `tiny1`);
  digest bumps use tofu replacement by design.
- `ai` publishes TCP 11434 on `tailscale0`; `openchamber` has a loopback-only
  8888 port exposed by manual `tailscale serve`; `ntfy` has no host port.
  `starship` has no ingress workload.
- `forgejo` still runs on `tiny1`. Moving it to `scadrial` is the target.

### Identity and secrets

- `.sops.yaml` has one age rule per workload. Host rules still keep PGP. About
  twenty blocks is enough to justify generating and drift-checking the file.
- The OCI `oci-tools-sops` tools volume exists for `tiny1`/`lab-default`.
  `silverbullet`, `decluttarr`, `homepage`, `immich-kiosk`, `pinchflat`, and
  `ntfy` consume it through `/tools/sops exec-env`; the volume also carries
  static busybox `/sh`, which `immich-kiosk` exposes at `/usr/bin` because its
  distroless image lacks a shell (`/bin -> usr/bin`). The wrapper fallback is
  not needed yet. The operator writes ciphertext and restarts the instance.
- No blackbox probe or alert covers `silverbullet`, `decluttarr`,
  `homepage`, `immich-kiosk`, `pinchflat`, or `ntfy`; a decrypt or startup
  failure is visible only through Incus/Caddy logs until a lifecycle probe
  exists.
- `openchamber` persists a Forgejo token and an SSH private key in plaintext on
  `/persist`. This is application-generated state, outside E9, but it means the
  host holds plaintext at rest. Accept or remove the persistence.
- `ntfy` mounts `/persist` writable; it is the settled E10 exception recorded
  in `docs/decisions.md` and the Exemptions table, with no recorded rationale.

### Recovery and backups

- `docs/recovery.md` has no recorded restore drill.
- Restic covers `tiny1`, `scadrial`, and the `starship` persist volumes. The
  `starship` desktop state and `ashyn`'s state have no offsite copy.
- Restic reads live volume directories. Forgejo SQLite and the Postgres volumes
  for Paperless and Immich are crash-consistent at best. Verify a restore, or
  add application dumps.

## Validation

These are acceptance tests for the closure path.

1. `system.installer.channel.enable = false` on a disposable closure. Expect
   `switch-to-configuration` exit 0.
2. VM base: qcow2 base, copy a closure, switch, reboot. Expect the new
   toplevel.
3. Cache: `file://` with `?compression=zstd`, signed, and GC'd on `tiny1`.
   Run `nix copy` from both hosts.
4. Tofu: generated NixOS instances use the base alias plus `ignore_changes` and
   OCI instances keep tofu-managed digests without `ignore_changes`, with no
   per-workload `incus_image`. A closure change produces an empty plan.
5. PR gate: lint, shell tests, `nix eval`, `nix flake check --no-build`,
   `tofu validate`, and explicit check builds, including base images, without
   building a workload closure.
6. `conformance`: `/run/current-system` equals the expected toplevel.
7. Recovery drills on one leaf, then one stateful service.

## Non-goals

- CAPN, Kubernetes, Nomad, or Colmena for roughly twenty single-instance
  services.
- `bootc` or ostree inside LXC.
- A second activation path beside `upgrade`, such as `nixos-rebuild`,
  `nixos autoUpgrade`, comin, or any converge loop.
- Incus snapshots or a snapshot manager.
- Per-workload images.
- Host nftables DNAT or host Caddy for workload ports. Proxy devices stay in
  the instance config.
- Per-workload host profiles for proxy or device configuration. Platform
  preseed stays a separate deploy.
- Ansible, mutable golden images, or imperative mutation of the root
  filesystem.
- Platform resources in a workload stack.
- Sops payload plaintext in git, state, plans, closures, or instance config.
- Shared sops keys and host-bind key injection.
- A central image service while the target host's project store suffices.
- Building or publishing OCI images. OCI images come from upstream registries by
  digest.
- A committed generated workload manifest. Workload metadata lives in the
  workload module.
- A secret manager until there are audited dynamic credentials or more than one
  operator.
- A mandatory LUKS dependency.

## Related

- [Current workloads](../workloads.md)
- [Network](../network.md)
- [Recovery](../recovery.md)
- [Decisions](../decisions.md)
- [Base images](../base-images.md)
- [Activation models](activation-models.md)
- [Workload contract](../../workloads/README.md)
