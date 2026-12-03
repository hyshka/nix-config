# Phase 0

> **Target, not current.** This plan describes the intended end state, not the
> behavior implemented in the tree.

Close the container-to-host-root path and the shared-key path before any secret
or artifact migration. No new tools: Nix edits, Incus commands, one maintenance
window per workload group.

Closure-path prerequisites and acceptance tests are in
[`end-state.md`](end-state.md); they are not Phase 0. This file is only the
idmap and identity migration.

## Guardrails

- Back up every data volume first. Prefer a fresh restic backup. An Incus
  snapshot on the `dir` pool is a full copy, so use it only if the free space
  covers it.
- Verify the restic snapshot for the volumes you touch, not just that the timer
  ran.
- One workload first. `samba` and one media workload cover the two hard cases:
  host binds and shared media ownership.
- Record `id`, `uid`, `gid`, and mode for every file that matters before the
  change. `find /mnt/storage -printf '%u %g %m %p\n'` is enough to compare after.
- Rollback is restoring `raw.idmap` and `security.nesting` in the preseed and on
  the instance, then restarting. Keep the old values in the change description.

## 1. Remove the host-root mapping

`raw.idmap = "both 0 0"` in the `nixos-container` profile maps container root to
host root. `security.nesting = true` gives CAP_SYS_ADMIN in the namespace. Any
workload shell is host root, and the host bind of the shared age key makes it a
fleet compromise.

Inventory first:

```bash
for i in $(incus list --format csv -c n); do
  printf '\n== %s\n' "$i"
  incus config show --expanded "$i" | grep -E 'raw.idmap|security.nesting|raw.lxc'
done
```

Instances that set their own `raw.idmap` override the profile. Those that
inherit it are the dangerous set.

Steps:

1. Change the preseed profiles: remove `"raw.idmap" = "both 0 0"`, keep
   `security.nesting` only where nested podman is required (`media-arr`,
   `media-download`), and set `security.idmap.isolated = "true"` on containers
   that do not override the idmap.
2. Preseed merges and does not delete. Removing a key from the Nix file leaves
   it on the live profile. Unset it explicitly once:
   `incus profile unset nixos-container raw.idmap --project <project>`.
3. Convert roots and data. Existing roots and volumes were written under
   host-root mapping, so their files are owned by host uid 0. Under an isolated
   idmap those files are unmapped. Either re-create the root and copy data
   through a shifted mount, or rewrite ownership to the container's subuid
   range. Treat this as a data migration, not a toggle.
4. Add `shift=true` or explicit idmap entries for each host bind, per
   workload. Shared `/mnt/storage` binds from different containers need
   matching mappings; one global shift breaks the others. Map the media
   uid/gid explicitly instead of mapping all of root.
5. Update the project's `restricted.idmap.uid` and `restricted.idmap.gid`
   allowlists: keep `13000` for the media gid, remove host id `0`, and keep
   `restricted.containers.lowlevel` blocked. Preseed merges here too; unset
   removed entries explicitly. If lowlevel is ever allowed, `raw.idmap` skips
   the allowlist check entirely.
6. Start one workload, verify ownership and access, then the next. Do not batch
   the whole fleet in one apply.

Acceptance: from inside each container, `id` shows an unprivileged root, and
`touch /mnt/storage/...` fails outside the declared writable paths. Host root
paths are not reachable.

## 2. One key per workload

Replace the three shared identities (`lxc-core`, `lxc-ai`,
`vm-forgejo-build-runner`) with one age identity per workload.

1. Generate the key on the operator machine with `age-keygen`. Create the
   identity volume if it does not exist, then push the private key with
   `incus storage volume file push` and mode `0400`. That is the volume's
   storage API, not an instance file push: the volume does not need to be
   mounted, and a stopped VM works. It needs a filesystem volume. Verify the
   guest can read it; on a shifted volume, host-side ownership may land on an
   unmapped id. Push into the running instance through the idmap if needed.
   The operator holds Incus access; CI never sees the key.
2. Commit only the age recipient and the re-encrypted files. `sops updatekeys`
   runs locally with the operator key.
3. Remove the `sops-age-key` disk device from the profiles and the
   `incus-secrets` service from both hosts.
4. Remove `/run/incus-secrets` from `restricted.devices.disk.paths` and unset it
   on the live projects.
5. Set `sops.age.keyFile = /persist/etc/sops/age.key`, or the identity volume
   path where there is no `/persist`. Do not use the SSH host key.
6. Rotate every existing workload's sops file to its new recipient in the same
   change as the key rollout.

Acceptance: workload A's key cannot decrypt workload B's file; no container has
a host path to a key; `incus config show` has no shared key device; CI has no
sops key.

## 3. Pin the floating uids

Pin the seven accounts called out in `recovery.md` (`forgejo`, `jellyfin`,
`openchamber`, `pinchflat`, `qbittorrent`, `sabnzbd`, `recyclarr`) to their
current numeric ids before touching idmaps. Do this in the same window as step
1 for those workloads only; otherwise a later idmap change renumbers them.

## 4. Runner and plan gate

The single `forgejo-runner-tofu` unit holds every Incus certificate, S3 key,
and `TF_ENCRYPTION`, and it can execute pull-request code.

1. Default PR jobs run `validate` and static checks with no credentials.
2. Keep PR plan opt-in through the `tofu-plan` label. Adding the label is the
   trust decision: the job gets the restricted certificate and state read, and
   no sops key. Document that in the workflow.
3. Keep no sops key on any runner. Secrets are ciphertext in the image; CI
   never decrypts.
4. Split the runner unit only when a second operator or an untrusted
   contributor appears.

Acceptance: a default PR job's `env` and `CREDENTIALS_DIRECTORY` contain no
Incus certificate, no S3 key, and no state key; the plan job has no sops key.

## 5. Project restrictions

- Narrow `restricted.devices.disk.paths` from `/mnt/storage` to the bind roots
  actually used (`/mnt/storage/mediacenter`, `/mnt/storage/hyshka`,
  `/mnt/storage/tm_share`).
- Move the `storage` pool out of `/mnt/storage/incus`, so the bind allowlist
  cannot reach the pool.
- Accept `restricted.devices.proxy` for now; record that a project certificate
  can bind any host port, and that the `tofu-plan` label is the gate.
- Set `restricted.snapshots = allow` only when schema-migrating upgrades need
  it; the live check keeps identity volumes snapshot-free. Budget one full copy
  of the largest migrating volume on the `dir` pool.

## 6. Backups and headers

- Identity volumes are in restic; verify a restore, then decrypt one workload
  and start it. Ciphertext is in git and needs no separate backup.
- If LUKS is adopted, run `cryptsetup luksHeaderBackup` and store the header
  off-host. A lost header destroys the pool.
- Record one restore drill in `recovery.md`.

## Ordering

1. Pin uids.
2. `samba` idmap migration.
3. One media workload idmap migration.
4. Remaining containers, one at a time.
5. Per-workload keys.
6. Runner and plan gate.
7. Project restrictions.
8. Backups and drill.

Steps 1-4 can be one window per workload group. Step 5 needs a second window
because each workload restarts when its key changes. Steps 6-8 are independent;
the plan gate can land first if the runner is the bigger exposure.
