# Decisions

One entry per settled choice, newest last. Record the choice and the
reason. Put details in the linked doc.

- **2025-01:** Use Cosmere worlds for baremetal host names.
  <https://stormlightarchive.fandom.com/wiki/Cosmere#Worlds>
- **2026-10:** Platform resources live in host `virtualisation.incus.preseed`.
  These are networks, pools, profiles, and restricted projects. OpenTofu never
  manages them.
- **2026-10:** Split workloads into the restricted Incus projects `lab-default`
  and `lab-gpu` by domain. The certificate is scoped to limit accidents.
- **2026-10:** CI applies on merge to `main` with a project-scoped certificate.
  Do not apply workloads manually. Qualified 2026-12-24: host NixOS deploys
  remain manual.
- **2026-10:** Address workloads as `<name>.incus` over DHCP. Avoid static
  addresses.
- **2026-11:** Identity comes from config, not from persisted runtime state.
  Use perlless and userborn. Pin uid and gid only where durable data exists.
- **2026-11:** Workload state lives in Incus volumes. Use `/persist` when a
  workload has several state directories.
- **2026-11:** `scadrial` runs the mainline kernel and hosts the control plane
  outside the CI root. It runs no Incus or home-manager.
- **2026-11:** OpenTofu state is on the `tiny1` SeaweedFS service. It is not
  inside a workload or the CI root, which the root can replace.
- **2026-11:** `scadrial` issues per-host certificates with the Cloudflare DNS
  challenge. The public zone points only at tailnet addresses.
- **2026-11:** The `hyshka.com` zone stays hand-edited in Cloudflare. The
  control plane must not depend on what CI can change.
- **2026-11:** `pkgs/caddy-cloudflare` pins Caddy and its plugin tree. Following
  nixpkgs broke on every Caddy bump.
- **2026-11:** Flake inputs update through the weekly workflow, not Renovate.
  Renovate cannot attach compare links for branch-tracked inputs.
- **2026-11:** Lint and validate read GitHub anonymously. A token is worse than
  none for these jobs.
- **2026-11:** Workload invariants and decisions live in `docs/workloads.md`
  and this file. State every new workload against them.
- **2026-11:** Default PR jobs are credentialless. `tofu-plan` is the opt-in
  trust decision.
- **2026-11:** Remove `raw.idmap = "both 0 0"`. Until it is gone, a workload
  shell is host root.
- **2026-11:** NixOS secrets are sops-in-guest with one age identity per
  workload on its own volume. CI holds no key.
- **2026-11:** OCI secrets use guest-decrypt with the workload's own key. There
  is no CI decryption and no per-app image build.
- **2026-11:** Generate identity keys outside CI. Commit only the public
  recipient.
- **2026-11:** LUKS is an optional disk-theft defense, not a dependency of
  secret delivery.
- **2026-11:** Use one tofu root, one state key, and one restricted certificate
  trusted on both hosts. Split only for a second operator or untrusted CI.
- **2026-11:** Activation is CD. A merge publishes and `upgrade` activates, with
  `hold` per workload. A `flake.lock` merge is the rollout gate. Qualified
  2026-12-24: hold is `tier = "hold"` on the workload contract; host deploys
  remain manual.
- **2026-11:** State trust by adversary. Per-workload keys defend against
  application compromise. Host root and CI are trusted. The guarantee is no
  plaintext at rest.
- **2026-11:** Do not use Incus snapshots. Make schema changes
  backward-compatible for one release or fix forward.
- **2026-11:** Static validation and review are mistake detectors, not a proof.
- **2026-11:** Caddy stays a Nix configuration. A route change rebuilds and
  restarts it.
- **2026-11:** Workload identity lives at `/persist/etc/sops/age.key`, not in
  the SSH host key.
- **2026-11:** Adopt the Incus-exec closure push for LXC and the VM. CI builds
  the closure, publish caches it, and `upgrade` switches in place. The root is
  mutable and regenerable. `/nix` is not durable.
- **2026-11:** Reject per-workload images. `dir` has no optimized image volume,
  the full image is unpacked on every rebuild, and the fingerprint coupling
  replaces the fleet. See `docs/plans/activation-models.md`.
- **2026-12:** `scadrial` exports SD-card health only. Its mainline kernel has
  no `vcio`, so `vcgencmd get_throttled` cannot work there and throttling is
  not tracked.
- **2026-12:** Reject the srvos input. Its server profile conflicts with the
  fleet and its useful defaults are a few local lines.
- **2026-12:** Headless appliances run UTC. Desktops keep `America/Edmonton`.
- **2026-12:** Hosts use userborn like the guests.
- **2026-12:** The comment gate skips `.forgejo/workflows/**`. Renovate
  rewrites the pinned-action version comments, which the diff gate would
  reject.
- **2026-12:** The Incus idmap base is a host property from
  `users.users.root.subUidRanges`. A restricted project refuses
  `security.idmap.base` and `security.idmap.size` at profile and instance
  level. One `1000000:1000000000` window with `security.idmap.isolated` unset
  fixes the base at `1000000` fleet-wide. `isolated` is the only drift vector
  and must stay unset, because the restricted certificate still permits it.
- **2026-12:** Workload closures use Niks3 on `tiny1`, backed by a private
  SeaweedFS bucket. Niks3 signs server-side, stores zstd NARs, and runs
  reference-aware GC from pins. CI gets a write token, not the signing key.
  Guests read through the proxy. Superseded 2026-12-24: only numbered workload
  pins remain; base images are not in Niks3; the earlier three-closure plus
  live/previous/base retention and 20G space budget are removed. See
  `docs/cache.md`.
- **2026-12:** PR validate runs lint, shell tests, `tofu validate`, `nix eval`,
  `nix flake check --no-build`, and explicit check builds. It is
  credentialless, and its paths allowlist drifted from the evaluation graph
  twice (#100, #102). #103 duplicates #102. Apply lives in the single
  `.forgejo/workflows/deploy.yml` chain with no paths filter: every main merge,
  including docs-only merges, runs apply, publish, and both upgrade tiers.
  This keeps apply first for every closure change without cross-workflow
  ordering. The trade-off is that docs-only merges also queue
  credential-bearing no-op applies, publishes, and upgrades. Superseded
  2026-12-24: runners are split by credential class with matching `runs-on`
  labels, and one `upgrade` job loops the ordered tiers through
  `upgradeTierOrder` instead of running both tiers as separate jobs; apply,
  publish, then upgrade still runs on every `main` merge.
- **2026-12:** Keep `security.nesting` on `media-arr`, `openchamber`, and
  `forgejo`. Each mounts a fresh procfs in a nested pid namespace, which the
  kernel blocks over LXC's masked `/proc` without nesting's clean proc at
  `/dev/.lxc/proc`. `silverbullet` moved to OCI with nesting off.
- **2026-12:** Grant `unix-char` per project, not per path. `lab-ai` owns the
  ROCm `/dev/kfd` passthrough. Incus has no path-scoped `unix-char`, a
  restricted disk source must be a directory, and a bound device node would
  miss the device cgroup allow, so the grant cannot be narrowed below a
  project. Preseed merges project config and never revokes a key. Removing one
  is an out-of-band `incus project unset` or a project delete.
- **2026-12:** Workload identities live at `/persist/etc/sops/age.key`. A
  workload without `/persist` gets a persist volume. The operator pushes the
  key into the `<name>-persist` custom volume at `/etc/sops/age.key` with
  `--uid <oci.uid> --gid <oci.gid>` and mode `0400`; the guest sees
  `/persist/etc/sops/age.key`. The volume API works when the guest mounts
  `/persist` read-only. A shifted volume stores raw container ids, so the
  volume API takes the same ids; root workloads use `0:0`.
- **2026-12:** Each workload file has its own workload age recipient plus the
  shared operator recipient in `.sops.yaml`. The operator age key replaces PGP
  on workload files. Host rules keep PGP.
- **2026-12:** A key rollout is a prep merge for the volume, an operator
  keygen, then one flip merge that sets the key path and re-encrypts. The flip
  never lands before the key exists.
- **2026-12:** Syncthing runs as its own workload on the shared `hyshka` bind.
  Local uid and gid are not preserved. Samba forces the workload's `syncthing`
  user so both writers share one host id.
- **2026-12:** OCI workloads are plain Terranix `resource.incus_instance`
  blocks. The NixOS workload option stays NixOS-only. Superseded 2026-12-24:
  OCI workloads use the typed `workloads.<name>` contract with
  `runtime = "oci"`.
- **2026-12:** Pin every account that owns data outside the root to the uid it
  already has. A shifted volume stores raw container ids on disk, so guest root
  is host uid `0` and an app uid is its numeric id. A config change replaces the
  instance and reallocates any unpinned id. `sonarr`, `radarr`, and
  `calibre-server` already take `config.ids.uids`. The rest are explicit.
- **2026-12:** An OCI workload sets its process identity with
  `oci.uid`/`oci.gid` and its volume root with `initial.uid`/`gid`/`mode`,
  because a distroless image has no entrypoint hook to drop privileges or set a
  umask. New files land `0644` and directories `0750`; `bindery` pairs
  `BINDERY_DIR_MODE=inherit` with a host default ACL to keep group write.
- **2026-12:** The OCI sops tools volume is per project on each host:
  `oci-tools-sops` is `tiny1`/`lab-default`, shifted (so workloads with and
  without `raw.idmap` can share it), guarded by `prevent_destroy`, and carries a
  world-executable static `sops` at `/sops`; `pkgsStatic.sops` is a normal Nix
  dependency of the tofu config. The operator pushes ciphertext to the
  workload's persist volume and restarts the instance; CI holds no sops key.
  Ciphertext lives in `workloads/*/secrets/*.yaml` as the rotation source.
- **2026-12:** Restic on `starship` covers all custom volumes as well as
  `/etc/ssh`, excluding Ollama model blobs that the workload re-pulls at boot.
  The `ai`, `openchamber`, and `caddy-starship` volumes hold workload age keys
  and app state and need an offsite copy. `tiny1` still owns pruning.
- **2026-12:** Nix jobs run on Starship's host runners, not in
  `forgejo-docker-runner` containers. Nix cannot sandbox inside unprivileged job
  containers; root builders create `/homeless-shelter`, and per-job stores make
  container cleanup slow enough to wedge Podman. The VM keeps only container
  jobs and no binary cache. `forgejo-cache-gc` is removed because its unbounded
  `podman ps` held the storage lock until reboot.
- **2026-12:** OCI secret files match the workload's process identity: push
  `age.key` and ciphertext with `--uid`/`--gid` equal to `oci.uid`/`oci.gid` and
  mode `0400`. Root workloads use `0:0`; distroless nonroot `immich-kiosk` uses
  `65532:65532`.
- **2026-12:** `oci-tools-sops` carries static busybox as `/sh`. `sops exec-env`
  executes its command through `/bin/sh -c`, which distroless images lack.
  `immich-kiosk` mounts the tools volume at `/usr/bin` because its `/bin`
  symlinks there.
- **2026-12:** Publish prints the toplevel and git revision to the job log only.
  It keeps no persistent revision record: this is a one-person repository and
  does not need an audit store, and cache loss is rare enough to rebuild from
  git and the job logs. See `docs/cache.md`.
- **2026-12:** Generic Incus base images are bootstrap-only, not workload
  closures, and get no Niks3 pin. OpenTofu owns one `incus_image` per project
  and kind in the static opt-in list (`platform.baseTargets` in
  `platform.nix`) and its project-scoped `nixos/base/<kind>` alias. Apply
  replaces the image and alias; the old image is deleted, and rollback is
  revert and apply. Workload closures
  carry Nix as well, so the active system profile is the client's GC root and
  no second base profile is needed. See `docs/base-images.md`.
- **2026-12:** Activation uses two ordered CI tiers, `default` then `critical`,
  derived from workload metadata in `upgradeTiers`. `critical = true` opts a
  NixOS workload into `critical`; undefined means `default`. `hold = true`
  skips a workload in both CI tiers. There is no automatic rollback: a failed
  probe stops its tier, and recovery is an operator revert in git or
  fix-forward picked up by the next main-branch run. Schema compatibility
  cannot be inferred automatically, and git revert is the recovery path.
  Superseded 2026-12-24: the contract uses `tier = "critical"` and
  `tier = "hold"`, and one CI `upgrade` job loops the tiers.
- **2026-12:** CI runners are split by credential class on `starship`:
  `validate`, `tofu`, `publish`, and `upgrade`. Validate and lint hold no
  deployment credential, publish holds only the Niks3 write token, upgrade holds
  only Incus access, and tofu holds the state, encryption, and Incus
  credentials. Every job that runs on `starship` has a `runs-on` label matching
  its runner label; `renovate` and `flake-checker` stay on `ubuntu-latest`. One
  `upgrade` job loops `platform.tiers` through `upgradeTierOrder` instead of one
  job per tier. See `docs/ci-runners.md`.
- **2026-12-24:** Rename the Incus OpenTofu root from `infra/` to `workloads/`.
  The backend state key stays `infra/terraform.tfstate`, and resource addresses
  and volume names do not change. Reserve `cloud/` as a future separate
  manual-only OpenTofu root; it is not created and is not wired into the
  `workloads/` app or CI. See `docs/workloads.md`.
- **2026-12-24:** Expose one flake app per OpenTofu root taking the command as
  an argument: `nix run .#workloads -- <command> [args...]`; bare invocation
  prints usage and exits 2. The lockfile moves to
  `workloads/.terraform.lock.hcl`. CI plan, apply, drift, and validate use the
  same app. See `workloads/README.md`.
- **2026-12-24:** Host NixOS changes, including Incus preseed and runner
  definitions, are deployed manually with `nh os switch` or `./deploy.sh`.
  CI applies workloads only and never deploys a host; workload apply must not
  depend on a new host profile.
- **2026-12-24:** `cache-pins` manages only numbered workload pins
  (`wl-<name>-0` through `wl-<name>-N-1`). The live, previous, and base pins and
  the `cache-pins base`/`switched` commands are removed. Base images are
  OpenTofu-managed `incus_image` resources, not in Niks3, with no pin or cache
  space formula. Operators delete old pins with `niks3 pins delete`; see
  `docs/cache.md`.
- **2026-12-24:** OCI workloads are apply-time only: no closure, no tier or
  hold, not in `incusUnits` or `upgradeTiers`, and no `upgrade` or health
  gating. An image change replaces the instance through apply; volumes survive.
  See `docs/workloads.md`.
- **2026-12-24:** OCI secret rotation is manual. The operator re-encrypts
  committed ciphertext, pushes it to the workload persist volume with the
  workload uid/gid and mode `0400`, restarts the instance, and verifies the
  volume copy. There is no rotation script and CI holds no sops key.
- **2026-12-24:** OCI ciphertext volumes stay writable when attached to one
  container. Ciphertext only needs read-only mounts when it is shared across
  multiple containers; splitting it onto a dedicated read-only volume adds no
  security for a single attachment and loses consistency, so it is not done.
- **2026-12-24:** Remove `ntfy`'s host port declaration and proxy device;
  Caddy routes `ntfy.home.hyshka.com` over the bridge and Grafana posts to
  `http://ntfy.incus:2586/grafana`.
- **2026-12-24:** Drop the unused UDP 443 declaration from the `caddy` workload;
  it declares TCP 80 and 443 plus the loopback-only admin port 2019. The
  `scadrial` host Caddy firewall still allows UDP 443 and stays host-owned.
- **2026-12-24:** Declare `starship`'s `default` storage pool in host preseed as
  `btrfs` image-backed at `/var/lib/incus/disks/default.img` with size
  `100GiB`, matching the existing live pool so the manual `starship` deploy
  leaves storage unchanged; verify the pool after deploy.
- **2026-12-24:** A pull request labelled `tofu-plan` runs
  `nix run .#workloads -- plan -refresh=false` and never publishes or upgrades.
  Main applies, and drift runs `plan -detailed-exitcode`.
- **2026-12-24:** NixOS VM workloads disable sshd
  (`services.openssh.enable = lib.mkForce false`); every NixOS workload closure
  also disables installer tools and `nixos-rebuild`, enables Nix and switch,
  sets a healthcheck, and does not open TCP 22. Access is through Incus exec,
  not SSH.
- **2026-12-24:** Every workload has one typed `workloads.<name>` contract
  (`runtime`, `remote`, `project`, `profile`, `ports`, `routes`, `tier`, and
  runtime-specific `nixos` or `oci`) plus one matching raw instance; volumes
  declare `name`, `remote`, `project`, and `lifecycle.prevent_destroy = true`.
  Evaluation rejects declaration, placement, route, dependency, image, and
  identity drift in `workloads/validate.nix`. The legacy `nixosImages`,
  `workloadPorts`, and `workloadRoutes` options are removed. OCI images must
  not use `:latest`; `pinchflat` is digest-only because only a `latest` tag
  exists, and the provider replaces an OCI instance when the image changes
  (`RequiresReplace`). Decommission removes the workload module and its volume
  guards together; see `docs/workloads.md`.
- **2026-12-24:** The runner credential split is current: four Forgejo runner
  instances on `starship` (`validate`, `tofu`, `publish`, `upgrade`) hold only
  their job class's credentials, and workflow `runs-on` labels match runner
  labels. Operator prerequisites are to register `validate`, `publish`, and
  `upgrade`, add their tokens to `hosts/nixos/starship/secrets.yaml`, replace
  the three placeholder UUIDs in `hosts/nixos/starship/forgejo-runner.nix`,
  deploy `starship` manually, and confirm all four labels online. `tofu` keeps
  its UUID and changes label from `trusted:host` to `tofu:host`. Operator
  tokens and UUIDs are not committed; see `docs/ci-runners.md`.
- **2026-12:** Release-tagged flake inputs (`niks3`, `lanzaboote`, `disko`,
  `catppuccin`, `superpowers`, `ponytail`, `openchamber`,
  `unocss-language-server`) are pinned in `flake.nix` and bumped one input per
  PR by the nightly tags check.
  `llm-agents` updates nightly. The weekly workflow updates `nixpkgs` and the
  remaining rolling inputs; `home-manager` and `nixvim` stay weekly because
  they publish release branches, not tags, and `terranix` stays weekly because
  its latest release tag `2.9.0` predates the `assertions` option used by
  `workloads/config.nix`. Compare links come from tags or the lock diff.
- **2026-12-29:** Restricted project device grants follow least privilege:
  allow a device class only when a workload in that project needs it. `lab-gpu`
  keeps `restricted.devices.proxy` off. See `docs/workloads.md`.
- **2026-12-30:** Workload policy exceptions are documented in
  `docs/workloads.md`; declare them in code only when a check consumes them.
- **2026-12-30:** Incus workloads ship logs to tiny1 Loki. NixOS workloads
  ship journald through Alloy and a push-only proxy; Loki stays loopback-only.
  Incus forwards lifecycle and server events for OCI instances, which lack
  journald; OCI application stdout is not shipped. See `docs/workloads.md`.
- **2026-12-30:** Shared custom volumes mount read-only, and secret-bearing OCI
  instances keep `security.nesting` off. `security.shifted` is required for
  ownership-pinned volumes and volumes shared across differing ID maps;
  single-attached volumes keep the default `false` so on-disk ownership stays
  under high subordinate IDs. Incus rejects mismatched ID maps at startup, so
  validation does not duplicate that check. Restricted-project device grants
  stay owned by host preseed; workloads cannot target the unrestricted `default`
  project.
- **2026-12-31:** `starship` has its own tailnet-only `caddy-starship` ingress
  workload. It owns TCP 80 and 443 on `tailscale0`, gets certificates through
  Cloudflare DNS, and routes explicit `openchamber` and `ollama` hostnames to
  the Incus bridge. Neither workload publishes a host port; the manual
  `tailscale serve` command and the `openchamber` ingress exception are gone.
  The `caddy` and `caddy-starship` workloads share `workloads/caddy/common.nix`.
  The new workload starts on `tier = "hold"` until its age key is provisioned;
  the cutover sequence is in `docs/workloads.md`.
