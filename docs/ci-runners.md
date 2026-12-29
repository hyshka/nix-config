# CI runners

Forgejo Actions jobs that run Nix run on four Forgejo Runner instances on
`starship`; `renovate` and `flake-checker` stay on `ubuntu-latest`. Each
instance is its own systemd service with its own registration, state directory,
and systemd credential set, so a job holds only the credentials its class needs.

| Instance | Label | Capacity | Credentials | Jobs |
| --- | --- | --- | --- | --- |
| `validate` | `validate:host` | 2 | none | `lint`, `tofu-validate`, `flake-nightly`, `flake-weekly` |
| `tofu` | `tofu:host` | 1 | AWS state keys, `TF_ENCRYPTION`, Incus client cert and key, pinned server certs, Incus remote config | `apply` (plan and apply), `drift` |
| `publish` | `publish:host` | 1 | Niks3 write token | `publish` |
| `upgrade` | `upgrade:host` | 1 | Incus client cert and key, pinned server certs, Incus remote config | `upgrade` |

Every instance runs on the host with the system Nix daemon and cache, so Nix
jobs never run in `forgejo-docker-runner` containers. Only `tofu` and `upgrade`
get a `RuntimeDirectory`, a `preStart` that writes the Incus remote config and
pins the server certificates, and the Incus client credential entries. The
`validate` instance holds no deployment credential at all, and pull request
validate and lint jobs carry no deployment environment.

`tofu` keeps the registration it already had: the `forgejo-tofu-runner-token`
sops secret and UUID `8534b8e5-3b3b-4561-8b0b-039c7b1c53f3`. Its label changed
from `trusted:host` to `tofu:host`.

## Operator prerequisites

`validate`, `publish`, and `upgrade` are new registrations. Before deploying
`starship`:

1. Register three runners in Forgejo under `Site administration`, `Runners`,
   `Create new runner`, and keep each registration token and UUID.

2. Add the tokens to `hosts/nixos/starship/secrets.yaml`:

   ```bash
   sops --config ./.sops.yaml hosts/nixos/starship/secrets.yaml
   ```

   The keys are `forgejo-validate-runner-token`,
   `forgejo-publish-runner-token`, and `forgejo-upgrade-runner-token`.

3. Replace the placeholder UUIDs in `hosts/nixos/starship/forgejo-runner.nix`
   with the registered UUIDs. The placeholders are
   `00000000-0000-4000-8000-000000000001`, `00000000-0000-4000-8000-000000000002`,
   and `00000000-0000-4000-8000-000000000003`.

4. Deploy `starship` manually.

5. Confirm in Forgejo that all four runners are online with the labels
   `validate:host`, `tofu:host`, `publish:host`, and `upgrade:host`.

Until those tokens exist in the sops file, `sops-install-secrets` fails on
`starship` and the new runner services do not start.
