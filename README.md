# nix-config

NixOS hosts, home-manager, and Incus workloads (LXC, VM, OCI)
provisioned with Terranix and OpenTofu. Secrets are sops-encrypted.

Start with [docs/workloads.md](docs/workloads.md) for workload architecture,
lifecycle, and runbooks.

## Quickstart

```bash
# Hosts: deployed manually, never by CI
nh os switch                       # rebuild and switch current NixOS host
nh home switch                     # standalone home-manager
./deploy.sh switch starship,tiny1  # build locally, copy, switch
./deploy.sh build tiny1            # build locally, copy to tiny1
./deploy.sh boot tiny1             # make the copied build the boot default

# Workloads: one OpenTofu root, applied by CI on main
nix run .#workloads -- plan        # preview workload changes
nix run .#workloads -- apply       # apply workload changes
nix run .#workloads -- validate    # eval + tofu validate, no credentials

# Gates
nix run .#lint                     # treefmt + hygiene hooks
nix run .#eval                     # evaluate every host, home, and workload unit
```

`nix run .#workloads -- help` shows the OpenTofu subcommands. `nix run .#publish`
publishes NixOS closures and `nix run .#upgrade -- <name>` activates one
workload closure; CI runs both on `main`. Host deploys remain manual.

## Layout

| Path | What |
| --- | --- |
| `hosts/` | NixOS host configs; `registry.nix` lists hosts once, host `incus.nix` owns Incus preseed |
| `platform.nix` | Shared fleet facts: cache, state, tiers, hosts bridge/pools/projects, base targets, inline routes, ids |
| `workloads/` | Terranix/OpenTofu workload root; one directory per workload and its typed contract |
| `cloud/` | Future separate manual-only OpenTofu root; not created |
| `home/` | home-manager entrypoints and modules |
| `modules/` | Reusable NixOS and home-manager modules |
| `overlays/`, `pkgs/` | Custom packages and overlays |
| `scripts/` | Shell scripts wrapped by flake apps, plus their tests |
| `docs/` | Canonical docs, decisions, and plans |

## Docs

- [Workloads](docs/workloads.md) - lifecycle, glossary, ownership, invariants, runbooks
- [Workload contract and validation](workloads/README.md)
- [End-state target](docs/plans/end-state.md)
- [Upgrade and activation](docs/upgrade.md)
- [Base images](docs/base-images.md)
- [Closure cache](docs/cache.md)
- [CI runners](docs/ci-runners.md)
- [Network](docs/network.md)
- [Recovery](docs/recovery.md)
- [Decisions](docs/decisions.md)
- Agent rules: [AGENTS.md](AGENTS.md)
