# Network

Facts live in the files named below. This page is the map.

## Hosts

| Host | Role | Runs |
| --- | --- | --- |
| `starship` | desktop, GPU | `ai`, `openchamber`, `caddy-starship` |
| `tiny1` | server, storage | every workload, plus SeaweedFS (tofu state) |
| `ashyn` | laptop | — |
| `scadrial` | high availability, control plane | AdGuard, Pocket ID, Caddy, restic, node exporter |

Every NixOS host joins the tailnet as its hostname. Host Incus remote addresses
are declared in `hosts/registry.nix`. The public `images`, `oci-docker`, and
`oci-github` remotes stay in `workloads/tofu.nix`.

## Incus

| Thing | Value | Owner |
| --- | --- | --- |
| Host remotes | `starship`, `tiny1` | `hosts/registry.nix` |
| Public remotes | `images`, `oci-docker`, `oci-github` | `workloads/tofu.nix` |
| Bridge on `tiny1` | `incusbr0` `10.223.27.1/24` | `hosts/nixos/tiny1/services/incus.nix` |
| Bridge on `starship` | `incusbr0` `10.166.156.1/24` | `hosts/nixos/starship/incus.nix` |
| Pool `default` on `tiny1` | `dir`, `/var/lib/incus/storage-pools/default`, SSD | host preseed |
| Pool `default` on `starship` | `btrfs`, `/var/lib/incus/disks/default.img`, 100GiB | host preseed |
| Pool `storage` | `dir`, `/mnt/storage/incus`, HDD | host preseed |
| Projects | `lab-default`; `lab-gpu` (tiny1) and `lab-ai` (starship) for device passthrough | host preseed |

`starship`'s preseed matches its existing `btrfs` image-backed `default` pool,
so the manual `starship` deploy should not change the pool; verify it after.
See [workloads.md](workloads.md#operator-prerequisites).

Workloads get DHCP addresses and are addressed as `<name>.incus`, which the
bridge's dnsmasq resolves. A container uses that resolver by default. A host
that dials `*.incus` needs the bridge routed explicitly. `tiny1` does this for
Prometheus.

Declare inbound ports in two places. Keep Incus `proxy` devices explicit in
each workload's `resource.incus_instance.<name>.device` list, because a proxy
opens a host listener. Every proxy `listen` and `connect` endpoint must be
`tcp:<address>:<port>[,<port>...]` or `udp:<address>:<port>[,<port>...]` with
comma-separated single ports and no ranges. Each `listen` port and protocol
must be declared in `workloads.<name>.ports`; entries default to `tcp`.
`workloads/validate.nix` rejects `bind=instance`, `unix:` listen or connect
addresses, malformed or non-TCP/UDP endpoints, and any listen port not
declared there with the matching protocol. Host-local listeners declare the
port with `interfaces = [ "lo" ]` so no external firewall exposure is added.
Those lists also generate the host firewall entries. `workloads/config.nix`
publishes them in `_meta`, and
`hosts/common/infra-ports.nix` applies them on the workload's host. `caddy` owns
`tcp:80,443` and terminates `*.home.hyshka.com`, rendering workload routes from
the flake's `workloadMetadata` output derived from `workloads.<name>.routes`,
without evaluating workload closures. It declares TCP 80 and 443 plus the
loopback-only admin port 2019; its unused UDP 443 declaration is removed. The
`scadrial` host Caddy still allows UDP 443 in its own host firewall, which stays
host-owned. The Home Assistant route stays
inline in Caddy because `haos` is not a tofu workload. Other workloads publish
their own ports. `samba` also declares UDP 5353 in its firewall list.
`workloads/samba/host.nix` runs Avahi on `tiny1` so clients discover the host's
LAN address rather than the container's NATed one. NetBIOS is disabled.
`syncthing` publishes TCP and UDP 22000 and exposes 8384 on the bridge so
Prometheus scrapes `syncthing.incus:8384`. `ntfy` has no host port or proxy
device; Caddy routes it over the bridge and Grafana posts alerts to
`http://ntfy.incus:2586/grafana`.

`caddy-starship` is the tailnet-only ingress workload on `starship`. It owns
TCP 80 and 443 on `tailscale0` plus the loopback admin port 2019, terminates
TLS for explicit hostnames through Cloudflare DNS, and renders routes from
`workloadMetadata` for the `starship` remote. `openchamber` and `ai` publish no
host ports; it reaches them over the bridge at `openchamber.incus:3000` and
`ai.incus:11434`.

## Control plane

Everything needed to deploy and recover stays out of the CI/CD `workloads/` root.

| Thing | Value | Owner |
| --- | --- | --- |
| DNS | `scadrial:53`, Quad9 DoH/DoT upstreams | `hosts/nixos/scadrial/services/adguard-home.nix` |
| TLS | `adguard.home.hyshka.com`, `auth.home.hyshka.com` on `scadrial:80,443`, per-host ACME via Cloudflare DNS | `hosts/nixos/scadrial/services/caddy.nix` |
| OIDC | `auth.home.hyshka.com`, `scadrial:1411` loopback | `hosts/nixos/scadrial/services/pocket-id.nix` |
| Backups | restic to B2 `storage-hyshka`, 03:40 | `hosts/nixos/scadrial/services/backups.nix` |
| Metrics | node exporter `scadrial:9100` and AdGuard exporter `scadrial:9618`, scraped by `tiny1` | `hosts/nixos/scadrial/services/monitoring.nix` |
| State store | SeaweedFS `tiny1:8333`, tailnet only | `hosts/nixos/tiny1/services/seaweedfs.nix` |
| Closure cache | Niks3 `tiny1:5751`, tailnet and bridge read-only | `hosts/nixos/tiny1/services/niks3.nix` |
| Logs | Push-only Loki proxy `tiny1:3030`; Loki loopback `127.0.0.1:3031`; Grafana on `tiny1:3002` | `hosts/nixos/tiny1/services/grafana/` |

`tiny1` allows TCP 3030 on `incusbr0` and `tailscale0`, and the tailnet ACL
lets `starship` reach `tiny1` on TCP 3030 so its workloads can push logs. The
proxy accepts only `POST /loki/api/v1/push`; Loki itself stays on loopback.

The AdGuard exporter logs in as the AdGuard Home web user. That user is `admin`
by default. Its password is the sops key `adguard_exporter_password` on
`scadrial`. The exporter's metrics name client hosts and queried domains. For
that reason its port is opened on `tailscale0` for the whole tailnet, not for
`tiny1` alone.

Router DHCP hands out `scadrial` and a public resolver. The second server keeps
browsing alive while `scadrial` is down. It cannot answer `*.home.hyshka.com`.

## DNS names

The `hyshka.com` zone lives on Cloudflare and is edited by hand. One wildcard
carries every name. Explicit records move individual labels off it.

| Record | Target | Notes |
| --- | --- | --- |
| `*.home.hyshka.com` | `tiny1` tailnet address | default for every name |
| `auth.home.hyshka.com` | `scadrial` tailnet address | overrides the wildcard |
| `adguard.home.hyshka.com` | `scadrial` tailnet address | overrides the wildcard |
| `openchamber.home.hyshka.com` | `starship` tailnet address | overrides the wildcard |
| `ollama.home.hyshka.com` | `starship` tailnet address | overrides the wildcard |

Cloudflare resolves the most specific name. A record for one label leaves the
rest on `tiny1`.

Certificates do not depend on these records. Caddy proves control with a
`_acme-challenge` TXT record through the Cloudflare API. A host therefore holds
a valid certificate before any traffic moves. The A record stays the real
cutover.

`tiny1`'s wildcard vhost ends in `abort`. A name that resolves there but has no
handler gets no response at all.
