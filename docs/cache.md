# Closure cache

Workload closures live in a Niks3 cache on `tiny1`. Publish writes them; hosts
and guests read through the read proxy. The cache holds sops ciphertext, never
plaintext secrets, and every narinfo is signed.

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
- `niks3-api-token`: at least 36 random characters, used by publish, pin
  rotation, and GC.
- `niks3-s3-access-key` and `niks3-s3-secret-key`: a SeaweedFS identity limited
  to the `nix-cache` bucket. It needs object get, put, and delete, list bucket,
  and lifecycle access for aborting incomplete multipart uploads. Do not reuse
  the tofu-state identity.

Add the same identity to the SeaweedFS `s3.json` secret. Publish jobs in the
deploy workflow receive a Niks3 token through their runner credential; the
token is not a sops key. Upgrade jobs do not export or use that token, but they
run on the same trusted runner service whose shared credentials directory
holds it, so there is no per-job credential isolation. The `trusted` runner on
`starship` also needs a `niks3-api-token` entry in
`hosts/nixos/starship/secrets.yaml` with the same value as `tiny1` before
deploying `starship`.

## Publish

`.forgejo/workflows/deploy.yml` is the single main-branch workflow. On every
push to `main`, including docs-only merges, it runs apply, then publish, then
the `default` and `critical` upgrade tiers in order. `workflow_dispatch` from
`main` runs the same chain; dispatch from another ref runs no jobs. Pull
requests only plan and never publish or upgrade. The workflow uses the `deploy`
concurrency group and does not cancel a run in progress.

The publish job runs `nix run .#publish`, which builds each
`incusConfigurations.<name>.config.system.build.toplevel` with
`nix-fast-build`, uploads cache misses to Niks3, and rotates the numbered
workload pins through `cache-pins`. The job reads the `niks3-api-token`
systemd credential from the `trusted` runner's `$CREDENTIALS_DIRECTORY`. It
holds no sops key and no signing key.

Upgrade jobs run after publish and need only Incus access. They do not export
or use AWS, S3, encryption, or Niks3 credentials, but they run on the same
trusted runner service whose shared credentials directory still holds those
credentials; this is not per-job credential isolation. They do not update the
`wl-<name>-live` or `wl-<name>-previous` pins; recording those remains a
separate `cache-pins switched` operation.

Cache hits skip the build and upload. Publish still rotates the numbered pins
when the desired toplevel differs from `wl-<name>-0`, and leaves an
already-current pin unchanged.

Each workload prints one line to the job log:

    publish: <name> <toplevel> <revision> built|cached

There is no persistent record of published revisions. The pins are the
retention state and the job log is the history.

## Retention

Pins are the retention record. Niks3 GC never removes a pinned closure or
anything it references.

| Pin | Meaning |
| --- | --- |
| `wl-<name>-0` through `wl-<name>-2` | Newest published closures for the workload, newest first |
| `wl-<name>-live` | Toplevel successfully switched to; updated only by `cache-pins switched` |
| `wl-<name>-previous` | Toplevel before the last successful switch; updated only by `cache-pins switched` |
| `base-container`, `base-vm` | Current generic base images |

Run pin changes with the server URL and token file in the environment:

    NIKS3_SERVER_URL=http://tiny1.tail7dfc7.ts.net:5751 \
    NIKS3_AUTH_TOKEN_FILE=/run/credentials/niks3-ci/token \
    nix run .#cache-pins -- workload app /nix/store/...-nixos-system-app

`nix run .#cache-pins -- workload <name> <toplevel>` rotates the numbered
slots. `base` updates a base pin. `switched` moves live and previous after a
successful probe. The numbered count is `CACHE_RETENTION_N`, default 3. Reducing
it removes the extra numbered pins on the next workload rotation.

Unpinned closures stay until they are older than the 24-hour GC cutoff. A recent
closure can therefore linger past N until the next GC run. Live, previous, and
base pins survive regardless of age.

## Space budget

The cache bucket, PostgreSQL, and upload staging all live on `tiny1`'s root
filesystem (`/dev/nvme0n1p1`, 230G). Reserve 20G for the host, leaving 74G for
the cache.

The upper bound is:

    N * sum of workload closure sizes + base image sizes + PostgreSQL overhead

Shared store paths make actual growth lower. Compressed zstd NARs are also
smaller than the uncompressed closure sizes used for this bound.

Before the first fleet seed, and before changing N, check the bound against
`df -B1 --output=avail /`. Start with N = 3. If the bound does not fit in 74G,
set `CACHE_RETENTION_N=2` for publish and let pin rotation drop the third slot.
The Grafana rule `Closure cache filesystem space low` warns when `/` on `tiny1`
passes 80% used.

## Recovery

The bucket and PostgreSQL are not backed up as unique state. If either is lost,
rebuild the cache from git: create the bucket, republish closures, and recreate
the pins. Guests keep their current generation while the cache is rebuilt.
