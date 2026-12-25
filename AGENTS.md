# AGENTS.md

Flake-based NixOS + standalone home-manager config, plus NixOS services running
in Incus containers and VMs. Secrets are sops-nix. Canonical workload
architecture and runbooks: [`docs/workloads.md`](docs/workloads.md).

## Gates

```bash
nix run .#lint      # prek: treefmt, hygiene, secrets, tags, comments, shebangs
nix run .#eval      # evaluate every host, home, and workload unit; fail on warnings
nix run .#workloads -- validate  # tofu validate; no credentials, no build
```

A change is done when `lint` and `eval` pass, plus `validate` for `workloads/`.
`nix flake check` only re-runs formatting; it is not the gate.

| Rule | Enforced by |
| --- | --- |
| Secret files are encrypted and their age recipients match `.sops.yaml`; every host is a recipient of the common secret | `scripts/check-sops.sh` in `nix run .#lint` |
| Hosts are listed once | `hosts/registry.nix`; NixOS, home-manager, Incus remotes, and SSH hosts derive from it |
| No plaintext private keys or tokens | `prek` `detect-private-key` and `betterleaks` (staged and tree); review covers the rest |

## Deploy

```bash
nh os switch        # also build, test, boot
nh home switch      # standalone home-manager
./deploy.sh switch starship,tiny1
./deploy.sh build tiny1
```

`deploy.sh` builds locally, copies the closure to `root@<host>`, then runs the
action (default `switch`) through `nh os`. Extra arguments go to `nh os`.
Host deploys are manual; CI applies workloads only.

## Where new things go

- `hosts/registry.nix` - host entry: system, `homeManager`, `incusRemote`
- `hosts/nixos/<host>/` - NixOS host config; `hosts/common/` is shared
- `home/hyshka/<host>.nix` - home entry, required when `homeManager` is set
- `modules/{nixos,home-manager}/` - reusable modules; register in `default.nix`
- `platform.nix` - shared fleet facts for host preseed and workloads
- `workloads/<name>/` - one Incus workload; `workloads/README.md` is the
  contract and validation reference, `docs/workloads.md` is the overview
- `scripts/` - shell wrapped by a flake app; `overlays/`, `pkgs/` - packages
- `docs/` - network, recovery, decisions, plans, workload docs; a new fact goes
  here, never into a second copy of an existing one
- `hosts/nixos/tiny1/services/grafana/` - Prometheus jobs
  (`prometheus.nix`), alert rules, and dashboards

Control-plane services live on `scadrial`, outside the `workloads/` root;
reasons in `docs/decisions.md`.

## Flake wiring

- `mkHome { system, hostname, username ? "hyshka" }` → `home/<user>/<host>.nix`.
- NixOS configs use `specialArgs = { inherit inputs outputs infra; }`.
- Adding a host: create `hosts/nixos/<host>/`, add it to `hosts/registry.nix`,
  and add `home/hyshka/<host>.nix` when the entry sets `homeManager`. Then
  `nix run .#eval`. Appliance hosts such as `scadrial` have no home config.

## Workloads

`workloads/config.nix` discovers `workloads/<name>/default.nix` into the typed
`workloads.<name>` contract (`workloads/schema.nix`, `workloads/validate.nix`).
Raw `resource.incus_instance` and `resource.incus_storage_volume` fragments
remain escape hatches. Read `workloads/README.md` before adding or changing a
workload, and `docs/workloads.md` for lifecycle and runbooks. Start from
`docs/plans/end-state.md`, the target where the two differ.

## Secrets

- sops-nix with age; rules live in `.sops.yaml` (per host and per container).
  New creation rules list age recipients only.

- Host age key:

  ```bash
  nix-shell -p ssh-to-age --run \
    'cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age'
  ```

- Rotate recipients: `sops --config ./.sops.yaml updatekeys <file>`

- Every NixOS workload, container or VM, uses its own age identity at
  `/persist/etc/sops/age.key` (`platform.sopsKeyPath`). The shared
  `modules/nixos/workload-sops.nix` sets `sops.age.keyFile`; workload configs
  do not repeat it. CI holds no sops key. OCI secret rotation is the manual
  runbook in `docs/workloads.md`; there is no script or CI key.

## Hooks

Git hooks run through `prek` (`prek.toml`), not `pre-commit`; `treefmt.nix`
stays the formatting source of truth. CI runs the same config.

## House style

Encode constraints in a type, assertion, test, or CI check; put public API
docs in `docs/`. Never leave `TODO`, `FIXME`, `HACK`, `XXX`, `NOTE`, or
`WORKAROUND`; open a Forgejo issue. Do not add `~keep`.

Commits use `type(scope): subject`: optional lowercase scope, imperative
subject, lowercase after the colon, at most 72 characters, no trailing
period. Types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`,
`build`, `ci`, `chore`, `revert`, `bump`. Say why in the body when it is not
obvious.

## Upstream schema

Use the Context7 MCP for upstream library, module, provider, and CLI schema; the
`context7-libraries` skill maps topics to library IDs.

## CI

`.forgejo/workflows`: apply and drift run on the `tofu:host` runner on `main`
only; pull request jobs carry no credentials. Runner classes and credential
isolation are in `docs/ci-runners.md`; reasons in `docs/decisions.md`.
