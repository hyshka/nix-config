# Workload upgrade

`nix run .#upgrade -- <name>` activates an existing NixOS workload closure on
its running instance. It is the only activation verb and is forward-only: a
failure stops and reports, and never rolls back or changes application data.
The target model is in [plans/end-state.md](plans/end-state.md); the workload
architecture is in [workloads.md](workloads.md).

## Command

```bash
nix run .#upgrade -- <name>
```

`<name>` must be a NixOS workload in `incusConfigurations`. OCI workloads and
unknown names are rejected before any guest command runs. The command is run
deliberately, one workload at a time, from a checkout or revision whose closure
was published to the cache.

The command uses existing flake outputs:

- `workloadMetadata.<name>` gives `remote` and `project`.
- `incusConfigurations.<name>.config.system.build.toplevel` gives the
  content-addressed target toplevel.

Nothing else is built. The command never builds a closure locally. The host
needs `incus` access to the workload's remote; the operator is expected to hold
it.

## Procedure

A guest already on the target toplevel (`/run/current-system` equals the
evaluated toplevel) skips copy, profile set, and switch, but still polls its
healthcheck. An already-live but unhealthy workload therefore fails. On
success it prints `upgrade: <name> unchanged <toplevel>`, while a workload
that was switched prints `upgrade: <name> live <toplevel>`.

Every guest command runs directly through `incus exec --project <project>
<remote>:<name> -- ...`. There is no guest helper script, status file, or
detached unit.

1. **Copy the closure from the signed cache.** The guest runs
   `/run/current-system/sw/bin/nix --extra-experimental-features nix-command
   --option narinfo-cache-negative-ttl 0 copy --from <cache-url> <toplevel>`.
   The explicit feature flag is required because the guest Nix configuration
   does not enable the `nix-command` experimental feature. Negative narinfo
   caching is disabled for the copy so a closure published after an earlier
   failed attempt is visible immediately. The `nix run .#upgrade` wrapper sets
   `UPGRADE_CACHE_URL` from `platform.cache.url` (`platform.nix`) when unset,
   and an explicit `UPGRADE_CACHE_URL` overrides it; running
   `scripts/upgrade.sh` directly requires `UPGRADE_CACHE_URL`. The copy uses
   only the signed cache; the guest's existing Nix configuration supplies
   cache trust. If the copy fails, no profile or switch command runs.
2. **Set the system profile.** The guest runs
   `/run/current-system/sw/bin/nix-env` with
   `--profile /nix/var/nix/profiles/system --set <toplevel>`. This is explicit
   because `switch-to-configuration` does not set the profile.
3. **Switch.** The guest runs `<toplevel>/bin/switch-to-configuration switch`.
   If it fails, the command stops and reports. It does not rerun profile-set
   or switch. An exit status of 255 is reported as a transport failure so the
   operator inspects the guest before retrying.
4. **Check the live system.** The host reads
   `readlink -f /run/current-system` inside the guest and requires equality with
   the target toplevel. A mismatch fails the command.
5. **Poll health.** The host runs
   `/run/current-system/sw/bin/healthcheck` inside the guest until it exits 0
   or the deadline passes. A missing healthcheck exits nonzero and fails the
   poll; installation of the file is part of the closure.

When activation is needed, copy, profile-set, and switch each happen once.
Only health is polled. Activation failure is not retried.

## CI activation

`.forgejo/workflows/deploy.yml` is the single main-branch chain. Every push
to `main`, including docs-only merges, runs `apply`, then `publish`, then one
`upgrade` job; there is no paths filter. A `workflow_dispatch` from a non-main
ref runs no jobs, and pull requests only plan.

The `upgrade` job reads the tier order from the flake and runs each tier in
turn:

```bash
order="$(nix eval --raw .#upgradeTierOrder \
  --apply 'names: builtins.concatStringsSep " " names')"
read -ra tiers <<<"$order"
if [ "${#tiers[@]}" -eq 0 ]; then
  echo "upgrade: upgradeTierOrder returned no tiers" >&2
  exit 1
fi
for tier in "${tiers[@]}"; do
  nix run .#upgrade-tier -- "$tier"
done
```

The job fails if `upgradeTierOrder` fails to evaluate or returns no tiers.
`upgradeTierOrder` is `platform.tiers` (`platform.nix`), so adding a tier needs
no workflow change; `upgrade-tier` validates its tier argument against the same
order.

Tier membership comes from Nix metadata in `upgradeTiers`. The tiers are
`default` first, then `critical` (`caddy` and `forgejo` today). Setting
`tier = "critical"` opts a NixOS workload in; null or `default` means
`default`. Setting `tier = "hold"` excludes a workload from both CI tier
lists; a local `nix run .#upgrade -- <name>` ignores `hold`. OCI workloads
have no tier and never run `upgrade`. Name order inside a tier carries no
dependency promise.

Each tier loops its workloads through `upgrade` and stops at the first
failure. There is no automatic rollback: the failed job stops the chain, and
the operator either reverts the change in git or fixes forward; the next
main-branch run activates the result. A guest already on the target toplevel
still has its healthcheck polled and fails the tier if it is unhealthy.
Failed tiers stop the chain. The job runs on the `upgrade` runner, which holds
only the Incus client certificate, key, pinned server certificates, and remote
configuration, so it has no AWS, S3, encryption, or Niks3 credential. It does
not touch cache pins; publish owns numbered pin rotation. See
[`ci-runners.md`](ci-runners.md).

`upgrade` requires a readable `$INCUS_CONF/config.yml` when `CI` is set, and
fails before any Incus call when the runner did not provide one. A local run
without `CI` keeps using the operator's normal Incus configuration.

## Healthcheck contract

The healthcheck is installed at the fixed path
`/run/current-system/sw/bin/healthcheck`. Workload modules set
`system.healthcheck.command`; the module in `modules/nixos/healthcheck.nix`
wraps it as a `writeShellScriptBin` at that path. Every NixOS workload in
`workloads/` sets `system.healthcheck.command`, and `nix run .#eval` asserts the
command is non-null. Probes use local sockets, unit state, devices, and
official local service endpoints. When the option is null, no healthcheck is
installed and activation fails at the health step.

The target closure must provide a script that:

- Exits 0 only when the workload is healthy and serving what the activation is
  expected to deliver.
- Exits nonzero when unhealthy, with any diagnostic text on stdout or stderr.
  The host captures the last status and output for its failure message.
- Is bounded and single-shot. It runs one check and exits; it must not wait,
  loop, poll, or retry inside the script. The host owns the retry loop and the
  deadline.
- Runs its checks locally inside the guest: local probes, sockets, unit state,
  or local HTTP calls. It does not depend on external reachability.

On the host, the defaults are a 120-second deadline, a 2-second interval, and a
10-second timeout per healthcheck call. The test suite overrides them with
`UPGRADE_HEALTH_TIMEOUT`, `UPGRADE_POLL_INTERVAL`, and
`UPGRADE_HEALTH_CALL_TIMEOUT`; operators may override them for a slow-starting
workload. While the deadline remains, a nonzero healthcheck means retry health
only. It never repeats profile-set or switch. Each failed attempt that will be
retried prints `upgrade: <name> healthcheck attempt <n> failed (exit <status>);
retrying` so CI logs show progress. At the deadline the command fails with the
last healthcheck status and output.

## Failure and recovery

There is no automatic rollback. The command does not change application data,
schema, or volumes. Recovery is to revert the configuration change in git and
let the next main-branch run activate it, fix forward, or run `upgrade` again
with the previous closure after it is published and cached.

- **Cache copy fails:** the old system keeps running. Fix the cache or network
  and rerun.
- **Switch fails or is interrupted:** the running system may be mixed and the
  profile may point at the new generation. Inspect the guest, then rerun or fix
  forward. A transport error (exit 255) is reported without retry; inspect the
  guest before rerunning.
- **Current-system mismatch or health timeout:** the new generation may be
  active but unhealthy. Inspect the guest and logs, then fix forward or revert.
- **Reset a workload:** `incus rebuild <base-alias> <name>` restores the
  generic base while keeping instance config, devices, volumes, and idmap.
  Then run `nix run .#upgrade -- <name>` to copy the closure and switch again.
  `/nix` is not durable, so closures must be re-pushed after a rebuild; durable
  state is only the declared volumes.

`incus exec` uses the Incus control path inside the guest, so a switch that
restarts guest networking does not drop the command. An externally forced
restart of the Incus agent or instance can drop the connection; the command
reports the failure rather than assuming success, and the operator inspects
the guest and reruns.

## Tests

```bash
bash scripts/test-upgrade.sh          # all suites
bash scripts/test-upgrade.sh env      # or activation, health
bash scripts/test-upgrade-tier.sh     # tier runner order and stop-on-failure
nix build .#checks.x86_64-linux.upgrade-tiers
```

The test suite uses a fake `incus` and checks the command order, cache-only
copy, stop-on-failure behavior, already-live skip with health still polled,
transport-error reporting, current-system verification, health polling, and the
`CI` environment check on `$INCUS_CONF/config.yml`.
`test-upgrade-tier.sh` checks tier evaluation, the deploy workflow's tier
loop including evaluation and empty-order failures, and stop-on-failure with a
fake `upgrade`. The tier membership check is
`nix build .#checks.x86_64-linux.upgrade-tiers`. The healthcheck module check
is `nix build .#checks.x86_64-linux.healthcheck-module`.

## Live validation

Validated on 2026-12-23 against the published workload closures on `tiny1`.

- **VM (`forgejo-docker-runner`):** `nix run .#upgrade --
  forgejo-docker-runner` returned 0 and printed the target toplevel. After
  `incus restart`, `/run/current-system` was the same toplevel and the
  healthcheck passed once the runner reconnected.
- **Leaf (`jellyfin`):** `nix run .#upgrade -- jellyfin` returned 0, printed
  `/nix/store/bjw1pl13i6skvpj99i21zr44lrq7m5n1-nixos-system-jellyfin-lxc-27.05.20261216.23bf328`,
  and the healthcheck passed.
- **Stateful (`paperless`):** `nix run .#upgrade -- paperless` returned 0 and
  health passed with 61 documents. `incus rebuild --project lab-default --force
  tiny1:nixos/base/container tiny1:paperless` reset the root to the generic
  base while keeping volumes. The resulting switch stopped `dhcpcd`,
  `resolvconf`, and `network-local-commands`, started `systemd-networkd` and
  `systemd-resolved`, and completed through the direct `incus exec` call.
  A second `upgrade` restored the workload; health passed and the database
  still contained 61 documents.
- **Skipped:** the manual revert drill was not run in this validation pass.

Observation: the first VM upgrade attempt failed because its initial
`dbus-broker` denied `org.freedesktop.systemd1.Manager.Subscribe`. Reloading
`dbus-broker.service` fixed the policy state; after reboot the policy remained
correct. An apparent invalid `calibre` cache entry was Nix's local negative
narinfo cache from an earlier pre-publish lookup; bypassing negative caching
made the valid, correctly signed narinfo resolve immediately.
