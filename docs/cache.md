# Closure cache

Workload closures live in a Niks3 cache on `tiny1`. Publish writes them; hosts
and guests read through the read proxy. The cache holds sops ciphertext, never
plaintext secrets, and every narinfo is signed. Base images are not stored in
Niks3; see [`base-images.md`](base-images.md).

## Service

| Thing | Value |
| --- | --- |
| Service | Niks3 on `tiny1`, with local PostgreSQL |
| Read URL | `http://tiny1.tail7dfc7.ts.net:5751` |
| S3 bucket | `nix-cache` on the local SeaweedFS at `127.0.0.1:8333` |
| S3 addressing | path style, HTTP, private bucket |
| Signing key | `nix-cache-1`, only in `tiny1`'s sops file |
| Public key | `nix-cache-1:7yLfCZE5Ne+JpeFrE0JbiqQsROI3wvutyhi2kB/927E=` |
| GC | daily at 03:30, 24-hour cutoff, Niks3 grace period |

Niks3 signs narinfos on the server. CI gets a write token, not the signing key
and not a sops key. The read proxy serves only GET and HEAD, and the bucket stays
private. Guests need no S3 credentials and cannot write to the cache.

The host and guest Nix configs trust the public key and set `require-sigs = true`.
An unsigned or wrongly signed narinfo is rejected before import.

## Secrets

`hosts/nixos/tiny1/secrets.yaml` needs these entries:

- `niks3-signing-key`: output of
  `nix key generate-secret --key-name nix-cache-1`. Keep the private key off CI.
- `niks3-api-token`: at least 36 random characters, used by publish and pin
  management.
- `niks3-s3-access-key` and `niks3-s3-secret-key`: a SeaweedFS identity limited
  to the `nix-cache` bucket. It needs object get, put, and delete, list bucket,
  and lifecycle access for aborting incomplete multipart uploads. Do not reuse
  the tofu-state identity.

Add the same identity to the SeaweedFS `s3.json` secret. The publish job in the
deploy workflow receives a Niks3 token through its runner credential; the
token is not a sops key. It runs on the `publish` runner, which holds only that
token, so no other job class can write to the cache. The `publish` runner on
`starship` needs a `niks3-api-token` entry in
`hosts/nixos/starship/secrets.yaml` with the same value as `tiny1` before
deploying `starship`. See [`ci-runners.md`](ci-runners.md).

## Publish

`.forgejo/workflows/deploy.yml` is the single main-branch workflow. On every
push to `main`, including docs-only merges, it runs apply, then publish, then
one `upgrade` job that loops the `default` and `critical` tiers in order.
`workflow_dispatch` from `main` runs the same chain; dispatch from another ref
runs no jobs. A pull request labelled `tofu-plan` runs plan only and never
publishes or upgrades. The workflow uses the `deploy` concurrency group and does
not cancel a run in progress.

The publish job runs `nix run .#publish`, which builds each
`incusConfigurations.<name>.config.system.build.toplevel` with
`nix-fast-build`, uploads cache misses to Niks3, and rotates the numbered
workload pins through `cache-pins`. The job reads the `niks3-api-token`
systemd credential from the `publish` runner's `$CREDENTIALS_DIRECTORY`. It
holds no sops key and no signing key.

The upgrade job runs after publish on the `upgrade` runner, which holds only
Incus access: no AWS, S3, encryption, or Niks3 credential. It does not touch
cache pins; publish owns numbered pin rotation.

Cache hits skip the build and upload. Publish still rotates the numbered pins
when the desired toplevel differs from `wl-<name>-0`, and leaves an
already-current pin unchanged.

Each workload prints one line to the job log:

    publish: <name> <toplevel> <revision> built|cached

There is no persistent record of published revisions. The numbered pins are
the retention state and the job log is the history.

## Retention

Pins are the retention record. Niks3 GC never removes a pinned closure or
anything it references. Only numbered workload pins exist:

| Pin | Meaning |
| --- | --- |
| `wl-<name>-0` through `wl-<name>-2` | Newest published closures for the workload, newest first |

On `starship`, the `publish` runner credential is
`/run/credentials/forgejo-runner-publish.service/niks3-api-token`; from another
host, point `NIKS3_AUTH_TOKEN_FILE` at a local copy of that token. Run pin
changes with the server URL and token file in the environment:

    export NIKS3_SERVER_URL=http://tiny1.tail7dfc7.ts.net:5751
    export NIKS3_AUTH_TOKEN_FILE=/run/credentials/forgejo-runner-publish.service/niks3-api-token
    nix run .#cache-pins -- workload <name> /nix/store/...-nixos-system-<name>

`nix run .#cache-pins -- workload <name> <toplevel>` rotates the numbered
slots. The numbered count is `CACHE_RETENTION_N`, default 3. Reducing it
removes the extra numbered pins on the next workload rotation.

Unpinned closures stay until they are older than the 24-hour GC cutoff. A recent
closure can therefore linger past N until the next GC run. Numbered pins
survive regardless of age.

## Obsolete pins

Earlier revisions created `wl-<name>-live`, `wl-<name>-previous`, and `base-*`
pins. `cache-pins` no longer creates or updates them, and base images are not
in Niks3. Delete any remaining old pins once with `niks3 pins delete`, using
the same `starship` publish-runner token path or a local token copy:

    export NIKS3_SERVER_URL=http://tiny1.tail7dfc7.ts.net:5751
    export NIKS3_AUTH_TOKEN_FILE=/run/credentials/forgejo-runner-publish.service/niks3-api-token
    niks3 pins list --names-only \
      | grep -E '^wl-.+-(live|previous)$|^base-' \
      | while IFS= read -r pin; do niks3 pins delete "$pin"; done

After deletion, unprotected closures age out at the next 24-hour GC run.

## Space and base images

The cache bucket, PostgreSQL, and upload staging live on `tiny1`'s root
filesystem. The Grafana rule `Closure cache filesystem space low` warns when
`/` on `tiny1` passes 80% used.

Base images are OpenTofu-managed `incus_image` resources built from the flake,
not in Niks3 and not pinned by the cache. Apply imports them into each opted-in
project. See [`base-images.md`](base-images.md).

## Recovery

The bucket and PostgreSQL are not backed up as unique state. If either is lost,
recreate the cache, republish workload closures from the desired git revision
with `nix run .#publish` (or a main-branch run), and verify the numbered pins.
Base images are not in Niks3 and are re-imported by workload apply from the
flake. Guests keep their current generation while the cache is rebuilt. Delete
any obsolete live, previous, or base pins if the PostgreSQL state survived.
