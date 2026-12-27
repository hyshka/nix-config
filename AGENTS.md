# AGENTS.md

Flake-based NixOS + standalone home-manager config plus Incus workloads.
Secrets use sops-nix. Workload architecture and runbooks:
[`docs/workloads.md`](docs/workloads.md).

## Gates

```bash
nix run .#lint    # formatting, hygiene, secrets, tags, comments
nix run .#eval    # evaluate all hosts, homes, workloads; warnings fail
nix run .#workloads -- validate  # tofu validate; no credentials
```

Run `lint` after every change. For eval, check only impacted flake outputs
(`nixosConfigurations.<host>`, `homeConfigurations.hyshka@<host>`,
`incusConfigurations.<workload>`) with warnings failing (see
`scripts/eval-units.sh`); run full `nix run .#eval` only when shared modules
or flake wiring change. Run `validate` for `workloads/` changes. A change is
done only when applicable gates pass with fresh output; `nix flake check` is
not a gate.

## Deploy

Host deploys are manual (`nh os switch`, `nh home switch`, `./deploy.sh`); CI
only applies workloads. See [`README.md`](README.md) for deployment details.

## Layout and wiring

- `hosts/registry.nix`: host metadata (`system`, `homeManager`,
  `incusRemote`); list each host once and derive NixOS, home-manager, Incus,
  and SSH from it.
- `hosts/nixos/<host>/`, `hosts/common/`: host config and shared modules.
- `home/hyshka/<host>.nix`: home entry required when `homeManager = true`.
- `modules/{nixos,home-manager}/`: reusable modules, registered in
  `default.nix`.
- `platform.nix`: shared fleet facts for host preseed and workloads.
- `workloads/<name>/`: one Incus workload; read `workloads/README.md` and
  `docs/workloads.md` before changing one.
- `docs/`: canonical facts and decisions; add new facts here, never as a
  second copy.
- `hosts/nixos/tiny1/services/grafana/`: Prometheus jobs, alerts, dashboards.

Control-plane services live on `scadrial` outside `workloads/` and have no
home config (see `docs/decisions.md`). To add a host, create
`hosts/nixos/<host>/`, add its registry entry, and add
`home/hyshka/<host>.nix` when `homeManager` is set; run targeted eval. NixOS
modules receive `inputs`, `outputs`, and `infra` through `specialArgs`.

## Workloads and secrets

`workloads/<name>/default.nix` declares the typed `workloads.<name>` contract
(`workloads/schema.nix`, `workloads/validate.nix`); raw
`resource.incus_instance` and `resource.incus_storage_volume` are escape
hatches. Read `workloads/README.md` for the contract and
`docs/plans/end-state.md` for the target where docs differ.

sops-nix uses age; `.sops.yaml` holds rules and key/rotation commands. New
creation rules list age recipients only; lint checks encryption and
recipients, including every host on the common secret. Each NixOS workload
container/VM uses `/persist/etc/sops/age.key` (`platform.sopsKeyPath`) via
`modules/nixos/workload-sops.nix`; do not repeat `sops.age.keyFile` in
workload configs. CI holds no sops key; OCI rotation is the manual runbook in
`docs/workloads.md`.

## Style and CI

- Hooks use `prek` (`prek.toml`), not `pre-commit`; `treefmt.nix` is the
  formatting source and CI uses the same config.
- Encode constraints in types, assertions, tests, or CI checks; put public API
  docs in `docs/`. Never leave `TODO`, `FIXME`, `HACK`, `XXX`, `NOTE`, or
  `WORKAROUND`; open a Forgejo issue. Do not add `~keep`.
- Never commit plaintext keys or tokens; `prek` runs `detect-private-key` and
  `betterleaks`, but review the diff.
- Commits: `type(scope): subject`; optional lowercase scope, imperative
  subject, lowercase after the colon, max 72 characters, no trailing period.
  Types: `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`,
  `ci`, `chore`, `revert`, `bump`. Explain why in the body when not obvious.
- Use Context7 MCP for upstream library, module, provider, and CLI schema;
  `context7-libraries` maps topics to IDs.
- `.forgejo/workflows`: apply/drift run only on `main` on `tofu:host`; PR jobs
  carry no credentials. Details: `docs/ci-runners.md`, `docs/decisions.md`.
