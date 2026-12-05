# AGENTS.md

Flake-based NixOS + standalone home-manager config, plus NixOS
services running in Incus LXC containers and VMs. Secrets are managed with
sops-nix.

## Layout

- `hosts/registry.nix` - host registry: system, home-manager flag, Incus remote
- `hosts/nixos/<host>/` - NixOS host configs (starship, scadrial, tiny1, ashyn)
- `hosts/common/` - shared host modules and secrets
- `home/hyshka/<host>.nix` - home-manager entrypoints per host
- `home/{cli,desktop,ai,nixvim}/` - reusable home-manager modules
- `home/ai/` - opencode config
- `modules/nixos/`, `modules/home-manager/` - reusable modules, exported as
  `nixosModules` / `homeModules`; register new files in the dir's `default.nix`
- `infra/<name>/` - Terranix-managed Incus containers and VMs
- `scripts/` - shell programs wrapped by flake apps (OpenTofu and image GC roots)
- `overlays/`, `pkgs/` - custom packages and overlays
- `docs/` - network map, recovery, decisions; `infra/README.md` for the
  workload model. Put new facts here, not in a second copy elsewhere.

## Commands

```bash
nix run .#lint         # prek: treefmt + hygiene hooks over all tracked files
nix run .#eval          # evaluate hosts, homes, and images (PR gate)
nix flake check        # eval the flake and run checks (formatting)

nh os build|test|switch            # current NixOS host
nh home switch                     # standalone home-manager
```

`deploy.sh [build|boot|switch|test] <hosts> [args]` runs
`nh os <action> .#<host> --target-host root@<host>` for a comma-separated host
list. The action defaults to `switch`; builds run locally and the closure is
copied to the target.

## Hooks

Git hooks run through `prek` (`prek.toml`), not the `pre-commit` package.
`treefmt.nix` stays the formatting source of truth.

Skip one hook with `PREK_SKIP=<hook-id>` (`PREK_SKIP=treefmt` while `flake.nix`
cannot evaluate). Never `git commit --no-verify`; CI runs the same config.

## How the flake is wired

- `mkHome { system, hostname, username ? "hyshka" }` builds `homeConfigurations`
  from `home/<user>/<host>.nix`.
- NixOS configs use `specialArgs = { inherit inputs outputs; }`.
- Adding a host: create `hosts/<platform>/<host>/`, add it to
  `hosts/registry.nix`, and add `home/hyshka/<host>.nix` when the entry's
  `homeManager` flag is set. Appliance hosts such as `scadrial` have none.

## Infrastructure (`infra/`)

Target model: [`docs/plans/end-state.md`](docs/plans/end-state.md). This file describes the
target shape and the current gap; where the two differ, the doc is the target.

OpenTofu/Terranix-managed Incus workloads. Apply is driven by CI (merge to `main`), not by hand.

- `infra/config.nix` auto-discovers every `infra/<name>/default.nix`, which sets
  `nixosImages.<name> = { configuration; kind ? "container"; }`.
  `kind = "container"` imports `infra/container.nix`; `kind = "virtual-machine"`
  imports `infra/virtual-machine.nix`.
- The Terranix `resource` option is a magic merge, so per-instance HCL
  (`resource.incus_instance."<name>"`, `resource.incus_storage_volume`, ...)
  goes directly in `infra/<name>/default.nix` and merges with the instance
  `config.nix` generates.
- Workloads default to the `lab-default` project; `config.nix` sets it on the
  generated `incus_instance`. A workload with a device
  passthrough sets `nixosImages.<name>.project = "lab-gpu"`, the second
  restricted project. Any resource written by hand (`incus_storage_volume`, ...)
  must set `project` itself.
- Platform is owned by the host, not tofu: networks (`incusbr0`), pools
  (`default`, `storage`), and the `nixos-container` profile come from
  `virtualisation.incus.preseed` in `hosts/nixos/<host>/…/incus.nix`. There are
  no `incus_network`/`incus_profile` resources.
- The target replaces per-workload images with one generic base plus closures
  in a signed cache. The tree still builds images; the closure path is not
  implemented. See [`docs/plans/end-state.md`](docs/plans/end-state.md).
- Until the closure path lands, a `flake.lock` merge replaces the fleet; hold it.
- State is in the S3 backend on the `tiny1` host, reached over the tailnet
  at `http://tiny1.tail7dfc7.ts.net:8333`. Credentials come from
  `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY`, encryption from `TF_ENCRYPTION`.
- VMs set `config."security.secureboot" = "false"` (unsigned UKI) and persist on
  an Incus filesystem volume mounted at `/persist`, shared over virtiofs. Do not
  use a block volume, ext4, or an in-guest `mkfs` for `/persist`.
- Disposable scratch for `forgejo-build-runner` lives on the VM root disk under
  `/var/lib/forgejo-cache`: podman's graphroot, the Renovate cache, and the
  binary cache the job containers substitute from. tiny1's pools are `dir`, so
  no block volume, and virtiofs is slow for many small files. `/persist` stays
  virtiofs and backup-worthy.
- Flake apps: `nix run '.#plan|apply|destroy|validate|image-roots'`; the target
  adds `publish`, `upgrade`, and `conformance`. Local runs authenticate with the
  CI client cert via `$INCUS_CONF`.

### VM secrets

A VM has no host bind-mount to inject the sops age key the way containers do.
Derive the age identity from the VM's SSH host key, persisted at
`/persist/etc/ssh/ssh_host_ed25519_key` (`sops.age.sshKeyPaths` in
`infra/virtual-machine.nix`). Bootstrap once with

```bash
incus exec <name> -- ssh-keygen -t ed25519 -N "" -f /persist/etc/ssh/ssh_host_ed25519_key
incus exec <name> -- cat /persist/etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age
```

then add that recipient to `.sops.yaml` and re-encrypt. Never keep a plaintext
age key on the local filesystem, and do not ship key material via cloud-init.

## Control plane (`scadrial`)

The services needed to deploy and recover the workloads are deliberately hosted
outside the `infra/` root that is continuously deployed. `scadrial` runs no Incus, no home-manager, and no workloads. Certificates are per-host with the Cloudflare DNS challenge. Do not proxy these names through `tiny1`'s Caddy.

## House style

- No explanatory comments in `.nix` files; the code and `git log` carry intent.
  Keep only short bootstrap/runbook steps that live nowhere else.
- New `.sops.yaml` creation rules use the age recipient only — no `pgp`.

## Secrets

- sops-nix with age; rules live in `.sops.yaml` (per-host and per-container).
- Host age key: `nix-shell -p ssh-to-age --run 'cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age'`.
- Rotate recipients: `sops --config ./.sops.yaml updatekeys <file>`.
- Never commit plaintext secrets.

## External docs

Use the Context7 MCP for upstream library, module, provider, and CLI schema. The
`context7-libraries` skill maps topics to the library IDs and query patterns to
use.

## Key inputs

`nixpkgs` (nixos-unstable); `home-manager`,
`sops-nix`, `nixvim`, `catppuccin`, `disko`, `lanzaboote`,
`impermanence`, `plasma-manager`, `nixGL`, `nixos-hardware`, `treefmt-nix`,
`llm-agents`, `openchamber-nix`, `zimfw`.

## CI

`.forgejo/workflows/`: `renovate.yaml` (self-hosted Renovate, rules in
`renovate.json`, token in the `RENOVATE_TOKEN` secret), `flake-inputs.yaml`
(weekly `nix flake update` PR with per-input compare links, run by
`.forgejo/scripts/flake-inputs.sh`; Renovate does not manage flake inputs),
`lint.yaml`
(`nix run .#lint`, plus `nix run .#eval` on pull requests), `flake-checker.yaml`,
and `tofu-apply.yml` /
`tofu-drift.yml` (both on the `nixos:host` runner, trusted, main-only) plus
`tofu-validate.yml` (PR, no credentials). Forgejo ignores `.github/workflows`
once `.forgejo/workflows` exists.
