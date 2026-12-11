# Workload end state

> **Target, not current.** This plan describes the intended end state, not the
> behavior implemented in the tree.

This document defines the target for Incus workloads: what "done" means, the
invariant each workload must satisfy, the check that reports the gap, and the
deliberate exemptions.

The tree still differs from this target. `AGENTS.md` and `infra/README.md`
describe the workload layout and point here. [Phase 0](phase-0.md) contains the
first fixes.

Revised 2026-11 after review. Activation revised 2026-11-30 to the Incus-exec
closure push; the rejected paths and the experiment results are in
[Activation models](activation-models.md).

## Status

Most decisions are settled. Implementation has not caught up.

| Part | State |
| --- | --- |
| Threat model | agreed: app isolation; host and CI trusted; disk theft low |
| Invariants and exemptions | agreed |
| Secret model | agreed: sops-in-guest, one key per workload |
| Activation | agreed: Incus-exec closure push; one base per kind; `switch-to-configuration`; no converge |
| Artifacts | agreed: generic base image + content-addressed closures in a signed cache; OCI by digest |
| Cache | agreed: signed, zstd, GC'd, on `tiny1`; retention N closures; `tiny1` dependency accepted |
| Snapshots | removed; migrations must be backward-compatible or fix-forward |
| PR gate | agreed: eval only, no image build |
| Identity bootstrap and recovery | design agreed; apps and drill not implemented |
| `nix run .#conformance` | manual done check, not a regression test |

## Open questions

Decide these before starting the related migration.

| Question | Why it matters | Blocks |
| --- | --- | --- |
| Cache transport and signing: `file://` on `tiny1`, or S3/SeaweedFS? Who holds the signing key, and what are the retention and GC rules? | The cache is an activation dependency; unsigned paths break trust, unpruned paths fill the disk. | Publish |
| Base image lifecycle: one LXC base and one VM base; how often, and how does a base update roll out? | A bad base breaks recovery. The base is a platform artifact. | Base and recovery |
| Uniform health contract: what path and command does every workload install? | `upgrade` gates rollback on it. | `upgrade` |
| Does `switch-to-configuration` via `incus exec` survive a switch that restarts networking or the agent? | Activation reliability and retry semantics. | `upgrade` |
| Does `incus rebuild` accept an OCI digest source? If not, use import-then-rebuild, or accept tofu replacement as the OCI exception. | Decides whether OCI uses the same verb. | OCI migration |
| Without snapshots, do schema migrations require one-release backward compatibility, a pre-upgrade restic backup, or fix-forward only? | Sets the rollback promise. | Stateful migrations |
| Who writes rotated OCI ciphertext to the secret volume: CI or the operator? | OCI ciphertext lives on a volume. | OCI secrets |
| Add restic for `starship` volumes (`ai`, `openchamber`), or accept loss? | Restic covers `tiny1` and `scadrial` only. | Recovery |

## Threat model

The primary threat is application compromise: a shell or process inside one
workload must not read another workload's secrets or data.

Host root is trusted. It can enter namespaces, read key volumes, and decrypt.
CI is trusted: one operator, private repository, one runner. Disk theft is low
priority.

The project certificate is scoped to limit accidents. It is not a security
boundary against CI. A project certificate can attach any volume in its
projects. E1 protects against a workload shell, not against the certificate.

The guest has a Nix **store client** (`nix`, `nix-store`, `nix-env`). It imports
and activates a closure; it does not evaluate or build the flake. CI remains the
only builder. `incus exec` runs as guest root; the project certificate can
already attach volumes and rebuild in its projects, so this does not widen the
project scope, but it is a powerful action.

## Basis

The activation comparison measured, on a `btrfs` scratch host with a 270.8 MiB
image and a trivial probe workload:

- **Update:** image 4.192 s downtime (stop, rebuild, start) versus closure
  0.191 s copy plus 1.455 s switch for 12 paths / 41,064 B compressed.
- **Service gap:** closure 0.273–1.059 s where measured; the image path is a
  full stop.
- **Recovery:** image 1.443 s warm on `btrfs`; closure 7.204 s with a NAR,
  ~4.4 s estimated with a cache.
- **Storage:** `dir` (15 of 17 workloads) has no optimized image volume and
  unpacks the full image on every rebuild, ~12 s/GiB; `btrfs`/`zfs` clone a
  per-pool image volume, but prewarm is `incus init` + `delete`, a workaround.
- **Artifact:** the image path imports and unpacks ~1 GiB per workload per
  revision; the closure path sends a per-path delta. The closure path is
  storage-independent.

The image path is faster at recovery on a CoW pool. The closure path is faster
at the common operation, the update, and its cost does not depend on the pool.
See [Activation models](activation-models.md).

## Model

Split the system by **foundation versus lifecycle**, and by **data versus
compute**. Do not split it by mutable versus immutable.

- OpenTofu (`tofu`) owns long-lived resources: instances, custom volumes,
  devices, ingress wiring, and the base image alias.
- The root is mutable and regenerable: a generic base plus a content-addressed
  closure. `/nix` is not durable; a reset re-pushes the closure.
- Secrets are ciphertext in the closure built from git. `sops-nix` decrypts
  payloads into the guest's tmpfs. The age private key is plaintext at rest on
  its own volume; that is accepted.
- One verb, `upgrade`, changes the running system: copy the closure, set the
  system profile, `switch-to-configuration switch`, probe. Apply provisions.
  Publish builds closures. Reset is `incus rebuild <base-alias>` plus `upgrade`.
- Platform preseed is a separate deploy. Workload apply must not depend on a
  new host profile.
- OCI images are pinned by digest and updated by Renovate. OCI is a separate
  exception, not the same verb until the digest-source question is settled.

This fleet is stateful, with one instance per service and no spare capacity.
The model is **in-place switch with an accepted service gap**. It makes no
zero-downtime claim. `switch-to-configuration` restarts changed units; it is
not a transaction. The health probe plus the previous generation is the
recovery path.

### Layers

| Layer | Owner | Contents | Lifetime |
| --- | --- | --- | --- |
| Host bootstrap and platform | NixOS host config | Incus enablement, pools, networks, profiles, restricted projects, CI certificate trust | Host generation |
| Workload foundation | OpenTofu | Instances, custom volumes, devices, ingress wiring, base image alias | Long-lived |
| Base artifact | CI publisher | One generic base per kind: shell, Nix store client, Incus integration, no workload | Replaceable, rare |
| Workload artifact | CI publisher | Content-addressed closure in a signed cache | Per revision |
| Activation | `upgrade` and CI | Copy, set profile, `switch-to-configuration`, probe | Per change |
| Recovery | Operator/CI | `incus rebuild` the base, re-push the closure, switch | Disaster/rebase |

## Invariants

`must` marks the end state. `should` marks tracked debt and may be exempt.

### Data and identity

**E1 (must). Per-workload identity, no shared key.**
Every secret-bearing workload has its own age identity on its own volume. No
other workload shell can read it. No key is shared between workloads, and no
shared key is bind-mounted from the host. `sops-nix` decrypts payloads into the
guest's tmpfs. The private key is plaintext at rest on the workload volume;
this is accepted. The project certificate can attach volumes in its projects;
that is trusted CI, not application isolation.

**E2 (must). Durable state is declared, never implicit.**
Every path that survives a root replacement is a custom volume or a declared
host bind. `/mnt/storage` is a host bind today; whether it moves to Incus
volumes is open. The allowed bind roots are `/mnt/storage/mediacenter`,
`/mnt/storage/hyshka`, `/mnt/storage/tm_share`, and `/mnt/storage/immich`.
Every volume sets `lifecycle.prevent_destroy` and has a decommission change that
removes guard and volume together. Pin uid/gid where durable data exists.
Container root is not mapped to host root. The host-side idmap that owns shifted
volumes is stable across rebuild, recreate, and restore.

### Activation

**E3 (must). The root is regenerable and activation never touches tofu.**
A base rebuild or a closure switch never touches tofu. Name, devices, volumes,
network identity, and the idmap survive. The instance references a stable base
alias, never a fingerprint. Tofu declares no NixOS artifact revision, so a
workload change produces an empty plan. `/nix` is not durable: it is rebuilt
from the closure. Durable state is only what E2 declares. OCI instances carry a
pinned digest and ignore it after create. No provider provisioners, no
boot-time key generation, and no state edits during an update.

**E4 (must). One activation verb, explicit activation.**
`nix run .#upgrade <name>` is the only path that changes the running system. It
copies the closure, sets `/nix/var/nix/profiles/system`, runs
`switch-to-configuration switch`, and probes a declared health signal. Run it
deliberately, one workload at a time, leaf workloads before ingress. Rollback
selects the previous generation by resolved toplevel path and is supported only
for schema-compatible changes. Reset is `incus rebuild <base-alias>` plus
`upgrade`, not a second activation verb. There are no Incus snapshots. A
workload that changes schema must stay backward-compatible for one release, or
fix forward under the migration policy. Secrets rotate through a new closure.
OCI ciphertext rotates on its volume. No converge path (`nixos-rebuild`,
`autoUpgrade`, comin) exists.

### Foundation and topology

**E5 (must). Long-lived resources live in the root that matches their
credential.**
Platform is host preseed or a dedicated platform root applied with an admin
credential. Workload stacks contain no platform resources and hold no admin
credential. CI uses one project-scoped certificate. That certificate is
trusted, not a boundary. Proxy devices and lab-ai char devices are
trusted-certificate capabilities, constrained by static assertions and review.

**E6 (should). One ingress per host, declared in Nix.**
Declare routes in the Caddy workload's Nix config, not during activation. A
route change rebuilds Caddy and restarts it; that is accepted and low
frequency. Put workload metadata in a plain attrset that Caddy can import
without the workload closure, so a workload change does not change Caddy's closure.
Do not commit a second generated manifest. Caddy on each host reaches workloads
over the local bridge. HTTP workloads publish no host ports; non-HTTP protocols
are declared exceptions. Health checks are observability; they do not drain a
single upstream and do not trigger rollback. `upgrade` owns the probe that
decides rollback. `starship` needs an ingress workload. The same wildcard name
covers both hosts; each Caddy issues and stores its own certificate.

**E7 (should). One credential set until there is a reason to split.**
Use one tofu root, one state key, one runner unit, and one restricted
certificate trusted on both hosts. Full details and split triggers are in
[Credentials and project restrictions](#credentials-and-project-restrictions).

### Artifacts

**E8 (must). Publish owns workload closures; tofu declares none.**
Publish builds `incusConfigurations.<name>.config.system.build.toplevel`, copies
it to the signed cache, and records the toplevel and git revision. Tofu declares
no per-workload `incus_image`, no `var.image_files`, and no NixOS artifact
revision. Apply builds nothing and stays cheap; it never builds or realizes a
closure. The generic base image is a platform artifact, published before
instance create; tofu references its stable alias. OCI images stay in the
upstream registry, pinned by digest. They are not built or published by this
pipeline. The digest is workload metadata; tofu ignores it after creation.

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
volume, mounted read-only. Prefer a pinned static `sops` binary on a host-level
read-only tools volume and `sops exec-file` or `sops exec-env`, with the argv in
the `oci.entrypoint` string, for example
`/tools/sops exec-file --filename /run/app.conf /secrets/app.yaml /usr/bin/app`.
Use a custom wrapper only when `sops exec-file` or `sops exec-env` cannot
express the secret layout. A pinned derived image is the fallback only when the
argv cannot be declared; that is a full image artifact per app and tag, so
avoid it. One secret format: sops, the same as NixOS, so there is one decryptor.
Bootstrap order is volume apply, key push, then instance create or rebuild. The
secret volume is attached to one instance; the tools volume is shared read-only
and holds no secrets. Per-instance idmap, no snapshots, no sops payload
plaintext at rest, no CI decryption, no token bootstrap. Host LUKS is optional.
Use this only when the app cannot run as a NixOS container; otherwise it stays
NixOS and uses sops-nix.

`readonly=true` is integrity, not confidentiality. With
`security.nesting = true` the guest has CAP_SYS_ADMIN in its namespace, so
read-only is intent, not a boundary. OCI instances that mount a secret volume
set nesting off. NixOS workloads with nested runtimes are separate; their
nested containers must receive secrets as files, not podman environment values.

## Secret model

### Decision

Three options were considered:

- **Shared sops key in-guest** (today). One key decrypts every workload that
  can reach another's ciphertext. Rejected as the target, kept only as debt.
- **Plaintext secret volume materialized by CI** (earlier draft). Rejected. It
  puts plaintext on the host, makes LUKS a boot dependency, moves decryption
  into CI, and adds a sync step, manifest, renderer, hash markers, and a
  stop-window on every rotation. It also needs a second writer for OCI.
- **One sops recipient per workload, decrypt in-guest** (chosen). Ciphertext is
  in the workload closure built from git. The private key lives on the
  workload's own volume. `sops-nix` keeps templates, permissions, and binary
  payloads. CI never decrypts. Rotation is a new closure and an `upgrade`, which
  the fleet already does.

The chosen model costs a one-time identity bootstrap per workload and makes
NixOS secret rotation ride the publish pipeline. A NixOS secret-only change
touches no tofu plan because tofu never sees the ciphertext; it changes one
closure and one `upgrade`.

### Delivery in NixOS containers and VMs

- `sops-nix` decrypts at activation into `/run/secrets` (tmpfs).
- The age identity is on the workload's own volume:
  `/persist/etc/sops/age.key`, or a small identity volume for a workload
  without `/persist`.
- The file is mode `0400`. On `/persist` the volume is writable; only the
  dedicated identity volume is mounted read-only.
- Do not use the SSH host key: containers run no sshd, and rotating SSH must
  not break decryption. The VM moves to the same dedicated key path; `/persist`
  is already in its initrd.
- The encrypted sops file is in the workload closure, built from git.

### Delivery in OCI

OCI has no sops agent, so it is **secret-free by default**. An OCI app that
needs secrets follows E10. Generate and push the key locally, exactly as for
NixOS; CI never sees it. Because `oci.entrypoint` replaces the image entrypoint
and command, the entrypoint string carries the decryptor and the original argv.
`byparr` holds no secrets and is the current example.

OCI rotation is not a closure rebuild: update the ciphertext on the secret
volume, then restart the app. The open question is whether CI or the operator
writes that volume.

### Identity bootstrap

Generate the key **outside CI**, with the operator's workstation age key:

1. `age-keygen` creates the keypair.
2. Create the identity volume through a volume-only apply.
   `nix run .#identity <name>` wraps the target, so the runbook never says "run
   tofu by hand".
3. `incus storage volume file push` the private key with mode `0400`. This is
   the volume's storage API, not an instance file push: the volume does not
   need to be attached, and a stopped VM works. It needs a filesystem volume,
   not a block volume. The operator holds Incus access; CI is not involved. On
   a shifted volume, verify that the guest can read the file. Host-side
   `--uid/--gid` may leave the file owned by an unmapped id. If so, push into
   the running instance through the idmap, or generate the key in-guest and
   read only the public half.
4. Commit only the age recipient and the re-encrypted sops files. The private
   key never enters git, tofu state, or CI.

The workload can then be created or rebuilt and reads the key at activation.
There is no boot-time keygen and no two-commit onboarding. CI sees only the
public recipient already in `.sops.yaml`.

`apply` does not inspect volume contents and does not fail when the key is
absent. The first boot may be degraded until the key is pushed. `upgrade`'s
health probe catches the condition.

### Rotation

For NixOS, change the sops file, publish, and run `upgrade`. Rotation rides the
publish pipeline. For OCI, update the ciphertext on the secret volume and
restart the app. CI never holds a sops key in either path.

### Recovery

Identity volumes are custom volumes. Restic covers the `default` pool on
`tiny1`; it does not cover `starship` yet. The restore drill must restore one
identity volume, decrypt that workload's sops file, and start the workload. If
both the volume and restic are lost, re-key and re-encrypt. That is accepted.

### Trust boundary

- **Application compromise** (the common case): a workload shell must not read
  another workload's secrets. The per-workload key and identity volume limit
  damage to one workload. This is what E1 buys.
- **Host root**: trusted. It can enter a namespace, read `/run/secrets` and the
  VM's tmpfs, read every key volume, and decrypt. That is break-glass and
  recovery. The claim is "no sops payload plaintext at rest on the host", not
  "no plaintext on the host".
- **CI**: trusted. The project certificate can mutate its projects. Repository
  access is the trust boundary.
- **Disk theft**: low priority. The host SSH key is plaintext on the root disk
  and decrypts host sops files. Per-workload keys on volumes add no exposure
  beyond that.

Accepted: host root, trusted CI, and disk theft. The operator's workstation age
key is used locally for `identity` and rotation commits.

### Disk encryption (optional)

LUKS is optional and out of scope for the secret model. If you adopt it, scope
it to the pool that holds identity and application volumes; do not assume
`/var/lib/incus` is the only data path. Back up the header with
`cryptsetup luksHeaderBackup`. Use PCR 7 or a signed TPM policy. PCR 11 is not
measured on `tiny1` (systemd-boot) and changes every generation on `starship`
(lanzaboote), so it cannot be the unattended-boot policy. No unattended boot
dependency on a recovery key.

## Activation and artifacts

### Base image

One generic base per kind (`container`, `virtual-machine`) per architecture. It
contains a shell, the Nix store client (`nix`, `nix-store`, `nix-env`) at a
fixed path outside `/run/current-system`, the Incus integration, and no
workload. The store client is a GC root, so a switch that replaces the system
profile does not remove the tool needed for the next import. No sshd, no
`nixos-rebuild`, no switch binary. The base is updated rarely; a base update is
a platform event: rebuild the base, re-push closures, switch, probe.

### Closure output

`incusConfigurations.<name>.config.system.build.toplevel`. The toplevel is
content-addressed, so `conformance` can compare it exactly.

### Publish

Publish builds the toplevel from the flake, copies the closure to the signed
cache, skips unchanged closures, and records the toplevel and git revision. The
cache is read-only to guests. Retention is N closures plus the previous
generation in the guest; the exact N and GC policy are open. No per-workload
images, no aliases, no `user.artifact.rev`.

### Transport and activation

1. CI builds the toplevel from the merged revision.
2. Publish copies it to the cache.
3. `upgrade` makes it available: `nix copy --from <cache> <toplevel>`.
4. Set the profile:
   `nix-env --profile /nix/var/nix/profiles/system --set <toplevel>`.
5. Run `<toplevel>/bin/switch-to-configuration switch`.
6. Probe `/run/current-system/sw/bin/healthcheck`.
7. On success, record the live toplevel. On failure, select the previous
   generation by resolved toplevel path and switch, or re-push it if it is
   gone.

`switch-to-configuration` does not set the profile; step 4 is explicit. It is
not a transaction. A failed switch can leave the running system mixed and the
profile pointing at the new generation. The probe plus the previous generation
is the recovery path, not a transaction.

### Failure behavior

- **Import fails:** the old system runs; retry or fix the artifact.
- **Switch fails part-way:** the running system may be mixed. Re-run the switch,
  or select the previous generation and switch.
- **Health fails:** select the previous generation and switch; re-push if it is
  gone. Do not roll back data automatically.
- **Base rebuild:** `/nix` and generations are gone; re-push the desired closure
  and switch. Volumes survive.
- **Cache unavailable:** no new activation; the running system stays. Rebuild
  from the recorded git revision.

### Recovery

1. `incus rebuild <base-alias> <name>` restores the generic base; instance
   config, devices, volumes, and idmap stay.
2. `upgrade` copies the desired closure and switches.
3. Probe health.
4. Verify the data and identity volumes.

### OCI

Pin OCI images by digest and let Renovate bump the digest. Use a Renovate regex
manager with the Docker datasource and `currentDigest`; a tag is optional. Do
not use `latest` or a mutable tag.

`upgrade` uses the same rebuild verb when `incus rebuild` accepts an OCI digest
source. If it does not, import the digest into the project image store and
rebuild from the fingerprint, or accept tofu replacement as the documented OCI
exception. Test this before migrating OCI workloads.

### Activation on main

Activation is CD. A merge that changes a workload publishes closures, then runs
three static `upgrade` jobs on `main` ordered by tier: leaves, stateful
services, then `caddy` and `forgejo`. Each job loops its tier and is a no-op
when `live == expected`. A workload with `hold = true` is skipped. A failed
probe stops that tier and rolls back that workload if the change is
schema-compatible. Re-running resumes. There is no wave state store.

Every merge to `main` that changes a closure activates the fleet after publish.
`flake.lock` PRs are hand-merged; the merge is the fleet rollout gate. `hold`
is the per-workload escape hatch for a maintenance window.

`forgejo` currently runs on `tiny1`. Upgrading it can drop runner log
visibility while the job continues. The target moves Forgejo to the `scadrial`
control plane to remove that self-dependency. Until then, accept the visibility
gap; do not add pipeline machinery for it.

### CI triggers

`tofu-apply` watches every path the tofu apps consume; its `paths` list is the
source of truth. `infra/config.nix` applies every overlay to every workload, so
an `overlays/` change is already a fleet-wide closure change. `tofu-validate`
runs on every pull request; it is credentialless and cheap.

### Concurrency

One concurrency group covers CI apply, publish, and upgrade. It does not cover
an operator running `nix run .#upgrade` locally. Single-operator discipline is
the control; do not claim the CI group prevents local races.

### Retention and disk budget

N closures per project in the cache plus the previous generation in each guest.
The base image is retained. Publish records the closure size. The budget is the
cache retention times the sum of closure sizes, plus the base images. Check
free space before a full cache population; a full cache fails activation.

### Migrations

There are no Incus snapshots. A schema-changing workload must stay
backward-compatible for one release, or follow the chosen migration policy in
[Open questions](#open-questions). Rollback to the previous generation is
supported only when the old schema is still readable. Everything else is
fix-forward.

## Credentials and project restrictions

### Tofu state and certificates

Use one tofu root and one state key for every workload. Trust one project-scoped
certificate on both hosts, scoped to the lab projects each host preseed declares
(`lab-default` plus `lab-gpu` on `tiny1` and `lab-ai` on `starship`). The
certificate cannot touch platform resources or another project. That scope
limits accidents; it is not a boundary against trusted CI. VMs live in the same
root and use the same certificate.

Split into per-stack roots, keys, and runners only when one of these appears: a
second operator, an untrusted CI consumer, or a measured blast radius.

`lab-gpu` provides the GPU device allowlist and keeps GPU attachment away from
`lab-default`. That is resource isolation, not domain aesthetics. Keep it while
a GPU workload exists. Merge it only if the device moves and the restriction
stops buying anything. Only `tiny1` preseeded it once `ai` left; an empty
project carries grants for no workload and widens the host certificate for
nothing.

`lab-ai` carries `/dev/kfd` for ROCm and exists only on `starship`. `unix-char`
has no path scoping, a restricted disk source must be a directory, and a bound
device node would still miss the device cgroup allow, so the char-device grant
cannot be narrowed below a project. Keep it on one workload.

### Project restrictions

These limit accidental blast radius. The certificate is trusted.

- `restricted.devices.disk.paths` must list the exact bind roots
  (`/mnt/storage/mediacenter`, `/mnt/storage/hyshka`,
  `/mnt/storage/tm_share`, `/mnt/storage/immich`), never `/mnt/storage` itself.
  When a host has no host binds, set `restricted.devices.disk` to `managed` or
  `block`; `allow` with an empty path list allows every path. Move the `storage`
  pool to a snapraid-covered path so a project certificate cannot read it
  through a media bind.
- `restricted.devices.proxy = allow` lets a project certificate create proxy
  devices. Keep it: samba, forgejo SSH, ntfy, and ingress need proxy devices,
  and workload networking stays in the instance config. Add a Nix assertion and
  review rule: no `bind=instance`, no `unix:` listen or connect, and only the
  declared TCP/UDP ports. This is a mistake detector, not a boundary. Remove
  per-app proxies as ingress consolidates.
- `restricted.devices.unix-char = allow` on `lab-ai` is required for
  `/dev/kfd`. Incus' physical GPU device passes `/dev/dri`, not `/dev/kfd`. A
  `disk` bind is not an option: a restricted source must be a directory, and the
  device cgroup denies a node mounted that way. Keep the grant on the
  single-workload project, and assert that the only char device is `/dev/kfd`.
- `restricted.containers.lowlevel` stays blocked. `raw.idmap` is validated
  against `restricted.idmap.uid/gid`, so per-workload media gid mapping needs
  `13000` in the allowlist. Remove host id `0` from both allowlists after the
  root mapping is gone. If lowlevel is ever allowed, `raw.idmap` skips the
  allowlist check entirely.
- `restricted.snapshots` stays at its default, `block`. There are no snapshot
  workflows.

## CI contract

| Stage | Runs | Credentials | Failure |
| --- | --- | --- | --- |
| `validate` | every PR | none | Blocks |
| `plan` | PR labelled `tofu-plan` | project certificate, state read, state key; no sops key | Report |
| `plan` | main | project certificate, state, state key | Report |
| `apply` | main | project certificate, state, state key | Stack stops |
| `publish` | main on closure change | project certificate | No activation |
| `upgrade` | main on any changed closure | project certificate | Previous generation if schema-compatible; otherwise fix-forward |

`validate` runs `tofu validate` and evaluates workload configurations with
`nix eval`. It does not build closures. A build failure lands on main after
merge; that is accepted.

Default PR jobs are credentialless. The opt-in plan job runs PR code with the
project certificate and state key. It can mutate `lab-default`, `lab-gpu`, and
`lab-ai`; repository access is the trust boundary. Use `-refresh=false`. The
provider still configures a remote, so the certificate is required.

CI never holds a sops key. Per-stack runner units are not required. Split
runners when a second operator or untrusted contributor appears.

## Conformance checks

`validate` on PRs is the only automated gate. `nix run .#conformance` is a manual
done check, not a regression test. Static rules that can fail before mutation
are Nix assertions and tofu `precondition` blocks. Everything else needs
operator access.

| Where | Access | Checks |
| --- | --- | --- |
| Apply time (tofu/Nix) | CI `validate` | Stack composition; no platform resources; stable base alias; no per-workload `incus_image`; no `var.image_files`; one key per workload; volume guards; uid pins; idmap pinned; proxy shape; lab-ai char device; no nesting on OCI secret volumes. |
| Live | operator or admin | Per-workload key is not shared; identity volume attached only to its workload; idmap is stable and not root-to-root; live `/run/current-system` equals the toplevel derived from the flake; base alias exists; certificate negative test. |
| Review | humans | E9. See below. |

E9 is not statically enforceable. A secret can be pasted into any Nix string,
`file.content`, or `environment.*`. The static pass and code review are mistake
detectors; no tool here proves the absence of plaintext.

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
| `caddy` | E6 | Owns 80 and 443 by definition | never |

`/mnt/storage` is a platform-level E2 exception, not a per-workload exemption.
`scadrial` services and host platform resources are out of scope. Nested runtimes
inside a workload are in scope as part of it; their secrets must be files, not
podman environment values.

## Known gaps

The tree does not match the target yet.

### Security and platform

- `raw.idmap = "both 0 0"` and `security.nesting = true` on the container
  profile. Any workload shell is host root. This is Phase 0.
- Per-instance `raw.idmap` overrides need the same treatment. `immich` uses
  `both 0 999`, which maps namespace uid 999 to host root. Inventory every
  override: `ai`, `openchamber`, `calibre`, `immich`, `jellyfin`, `media-arr`,
  `media-download`, `pinchflat`, `samba`.
- `restricted.idmap.uid` and `.gid` include host id `0`, so the root mapping can
  be re-added after Phase 0. Remove `0`, keep lowlevel blocked, and allow
  `13000` for the media gid.
- `security.idmap.isolated` is still settable through the restricted
  certificate and would move the base on recreate or restore, leaving shifted
  volumes unmapped. Keep it unset; the base mechanism is in
  `docs/decisions.md`.
- Shared sops identities: `lxc-core`, `lxc-ai`, `vm-forgejo-build-runner`,
  plus the host bind at `/run/incus-secrets`.
- `restricted.devices.disk.paths` allows `/mnt/storage`, which contains the
  `storage` pool at `/mnt/storage/incus`. Narrow it to the bind roots and move
  the pool to a snapraid-covered path.
- `restricted.devices.disk = allow` with an empty path list would allow every
  host path. Set `managed` or `block` when no host bind remains.
- The planned narrow allowlist must include `/mnt/storage/immich`. Narrowing
  without it breaks `immich`.
- `restricted.devices.proxy = allow` has no static assertion yet. Add the rule
  forbidding `bind=instance` and `unix:` addresses.
- `restricted.devices.unix-char = allow` on `lab-ai` has no assertion yet.
  Assert the only char device is `/dev/kfd`.
- Preseed merges project config and never revokes a key. A restriction removed
  from `hosts/nixos/*/incus.nix` stays live until someone unsets it or deletes
  the project.
- Unpinned uid/gid for `forgejo`, `jellyfin`, `openchamber`, `pinchflat`,
  `qbittorrent`, `sabnzbd`, and `recyclarr`.
- The single `forgejo-runner-tofu` service holds every credential. It is trusted
  while one operator has repository access. Split it when that changes.

### Artifacts and activation

- Per-workload `incus_image` resources, `var.image_files`, and image GC roots
  are still in tofu and the flake; apply still builds images. Publish builds
  closures, not yet implemented. `incusConfigurations` now exists for the eval
  gate.
- `incus_instance.image` still references the image fingerprint, so an image
  change replaces the whole fleet. The base alias and `ignore_changes` are not
  in place. Do not merge a `flake.lock` PR until the closure path can activate.
- `system.installer.channel.enable` is unset, so `nix-channel-init.service`
  fails and every `switch-to-configuration` exits 4. Set it to `false` before
  gating on the exit code.
- The uniform `healthcheck` module does not exist.
- The cache, signing key, retention, and GC do not exist.
- The LXC and VM base images do not exist.
- The PR `nix eval` gate runs as a step in the `lint` job, not in the
  `validate` job in the table above; that placement is a deviation from the CI
  contract. PR validation evaluates every host, home, and workload
  configuration.
- OCI images are tagged, not digest-pinned. The Renovate regex manager does not
  exist. `byparr` is the only OCI workload.
- `incus rebuild` with an OCI digest source is not tested.
- `ai`, `openchamber`, and `ntfy` publish host ports; `starship` has no ingress.
- `prevent_destroy` guards make `destroy` fail by design, and no decommission
  app exists.
- `forgejo` still runs on `tiny1`. Moving it to `scadrial` is the target.

### Identity and secrets

- Identity uses the SSH host key on the VM. Move to
  `/persist/etc/sops/age.key`; containers have no sshd, so they need the
  dedicated path too.
- `.sops.yaml` still uses `pgp` and shared rules. Migrate to age-only
  per-workload rules; about twenty blocks is enough to justify generating and
  drift-checking the file.
- `nix run .#identity` does not exist; there is no volume-only apply app.
- The OCI `sops exec-file`/`exec-env` tools volume and wrapper fallback do not
  exist.
- `openchamber` persists a Forgejo token and an SSH private key in plaintext on
  `/persist`. This is application-generated state, outside E9, but it means the
  host holds plaintext at rest. Accept or remove the persistence.

### Recovery and backups

- `docs/recovery.md` has no recorded restore drill.
- Restic covers `tiny1` and `scadrial`, not `starship`. `ai` and `openchamber`
  state has no offsite copy.
- Restic reads live volume directories. Forgejo SQLite and the Postgres volumes
  for Paperless and Immich are crash-consistent at best. Verify a restore, or
  add application dumps.

### Documentation

- `docs/plans/oci-migration.md` still calls secret delivery an open problem;
  rework it after this document is final.

## Validation

These are acceptance tests for the closure path, not Phase 0.

1. `system.installer.channel.enable = false` on a disposable closure; expect
   `switch-to-configuration` exit 0.
2. VM base: qcow2 base, copy a closure, switch, reboot; expect the new
   toplevel.
3. Cache: `file://` with `?compression=zstd`, signed, GC'd on `tiny1`;
   `nix copy` from both hosts.
4. Tofu: base alias plus `ignore_changes`; no per-workload `incus_image`; a
   closure change produces an empty plan.
5. PR gate: `nix eval`/`validate` without building a closure.
6. `conformance`: `/run/current-system` equals the expected toplevel.
7. Recovery and rollback drills on one leaf, then one stateful service.

## Non-goals

- CAPN, Kubernetes, Nomad, or Colmena for roughly twenty single-instance
  services.
- `bootc` or ostree inside LXC.
- A second activation path (`nixos-rebuild`, `nixos autoUpgrade`, comin, or
  any converge loop) beside `upgrade`.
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

- [Phase 0](phase-0.md)
- [Network](../network.md)
- [Recovery](../recovery.md)
- [Decisions](../decisions.md)
- [Activation models](activation-models.md)
- [OCI migration](oci-migration.md)
- [Workloads](../../infra/README.md)
