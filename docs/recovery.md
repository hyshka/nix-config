# Recovery

This file lists what has to survive disk loss and where the copies are.
Sources: `hosts/nixos/tiny1/services/restic.nix`, `snapraid.nix`,
`workloads/*/default.nix`, and `workloads/virtual-machine.nix`.

## What matters

| Data | Where | Copy |
| --- | --- | --- |
| Secrets | sops files in git; one age key per workload at `/persist/etc/sops/age.key` | git, the operator age key off-machine, and restic for the key volumes |
| Host identity | SSH host key at `/boot/firmware/ssh/` on `scadrial` and `/etc/ssh` elsewhere | restic on `tiny1`, `starship`, and `scadrial`; manual copy for `ashyn` |
| Workload state | `default` pool, `/var/lib/incus/storage-pools/default/custom/` | restic |
| Media and shares | `/mnt/storage`, a mergerfs view over a 4 bay enclosure | snapraid parity, plus restic for the listed paths |
| Host config | this repo | forgejo |

## Restic

Backups go to the Backblaze B2 bucket `storage-hyshka`. `tiny1` runs at 03:00
with `--keep-daily 7 --keep-weekly 5 --keep-monthly 12 --keep-yearly 2` and
owns pruning. `scadrial` runs at 03:40 and `starship` at 04:20 with no prune
options. All three use `runCheck`.

Credentials are the sops secrets `restic_password` and
`restic_environmentFile` on each host. `tiny1` also runs
`restic check --read-data-subset=n/28` at 06:30 on a timer that advances one
bucket per UTC day. Data verification walks the whole repository over 28 runs.
It publishes `restic_data_check_success` and
`restic_data_check_last_success_timestamp` for alerting. Alerts for any
snapshot in the repository come from the `restic` exporter on `tiny1`.
Per-host `client_hostname` labels cover every backup client.

`tiny1` covers `/etc/ssh`, `/mnt/storage/{hyshka,immich}`, `/var/lib/nixos`,
`/var/lib/private/seaweedfs`, and
`/var/lib/incus/storage-pools/default/custom/`. The `samba-tm_share` and
`syncthing-persist` volumes are in the custom path:
`lab-default_samba-tm_share` and `lab-default_syncthing-persist`. The hyshka
tree is owned by the syncthing workload's user, host `1000237`. A restic
restore onto a different host needs a `chown`, or pull through Syncthing.

`scadrial` covers `/etc/ssh`, `/boot/firmware/ssh`, `/var/lib/caddy`,
`/var/lib/pocket-id`, and `/var/lib/private/AdGuardHome`. `starship` covers
`/etc/ssh` and `/var/lib/incus/storage-pools/default/custom/`, which holds the
`ai`, `openchamber`, and `caddy-starship` persist volumes. Ollama models at
`lab-ai_ai-persist/var/lib/private/ollama/models` are excluded because Ollama
pulls them at boot. Thumbnails, transcodes, and `.snapshots` are excluded.

`starship` also runs a monthly restore test on the 15th at 04:40. It restores
the custom volumes and publishes `restic_restore_*` metrics through its node
exporter to `tiny1`. The test fails when the restore has no files.

The AdGuard metrics exporter reads the AdGuard API as the web user. Changing
that password in the UI also means updating the `adguard_exporter_password`
sops key on `scadrial`. That change restarts `adguard-exporter.service`.

```bash
restic -r s3:s3.us-west-000.backblazeb2.com/storage-hyshka snapshots
restic -r s3:s3.us-west-000.backblazeb2.com/storage-hyshka \
  restore latest --target /mnt/restore
```

## Snapraid

`/mnt/storage` is a mergerfs view over `/mnt/disk1` and `/mnt/disk3`. Parity is
on `/mnt/parity2`, and content files are at `/var/snapraid.content` and per
disk. Snapraid protects against a disk failure, not against deletion or a bad
write. `snapraid fix` rebuilds missing data. `snapraid sync` refreshes parity.

## Order

1. Reinstall the host and restore its SSH host key first. Use
   `restic restore latest --host <host> --include /etc/ssh --target /mnt/restore`,
   or `--include /boot/firmware/ssh` on `scadrial`. The firmware partition
   keeps no Unix modes, so `chmod 600` the restored key. Without the key the
   host cannot decrypt its own sops files. `restic_password` opens with your
   PGP key, not the host key. With only the user key, re-encrypt via
   `sops --config ./.sops.yaml updatekeys <file>`. Check the restored key with
   `SOPS_AGE_SSH_PRIVATE_KEY_FILE=<key> sops decrypt --extract
   '["restic_password"]' <secrets.yaml>`.
2. Add the age recipients back to `.sops.yaml` if a key changed. Then run
   `nix run .#workloads -- apply` to recreate instances and empty volumes.
3. Stop the instance, restore its volume directory from restic, and start it.
   The directory is `custom/<project>_<volume>` under the `default` pool, for
   example `custom/lab-gpu_jellyfin-persist`.
4. Rebuild media from parity, or restore the restic path list above.
5. `nix run .#workloads -- plan` should be empty when the lab matches the repo.

Volumes carry `lifecycle.prevent_destroy = true`. Do not remove the guard to
delete a volume during recovery; normal decommission removes the workload
module, its volumes, and their guards together as in
[workloads.md](workloads.md#tasks-files-commands-and-checks). Do not run
`nix run .#workloads -- destroy`.

## Activation and rollback

- The VM mounts `/persist` in initrd so sops can read its age key before
  activation. It runs no sshd; enter through Incus, not SSH.
- Boot menus keep 5 generations through `configurationLimit`. Older
  generations stay in the store until `nh clean`, but you cannot select them at
  boot.

## Known gaps

- `starship` desktop state and `ashyn`'s state have no restic copy.
- Volumes on the `storage` pool at `/mnt/storage/incus` rely on snapraid, not
  restic.
- No restore drill is recorded yet. The steps above are the intended path, not
  a verified one.
