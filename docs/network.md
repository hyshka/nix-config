# Network

Facts live in the files named below; this page is the map.

## Hosts

| Host | Role | Runs |
| --- | --- | --- |
| `starship` | desktop, GPU | `ai`, `openchamber` |
| `tiny1` | server, storage | every workload, plus SeaweedFS (tofu state) |
| `ashyn` | laptop | — |
| `scadrial` | high availability, control plane | AdGuard, Pocket ID, Caddy, restic, node exporter |

All NixOS hosts join the tailnet as their hostname. Host Incus remote addresses
are declared in `hosts/registry.nix`; the public `images` and `oci-github`
remotes stay in `infra/config.nix`.

## Incus

| Thing | Value | Owner |
| --- | --- | --- |
| Host remotes | `starship`, `tiny1` | `hosts/registry.nix` |
| Public remotes | `images`, `oci-github` | `infra/config.nix` |
| Bridge on `tiny1` | `incusbr0` `10.223.27.1/24` | `hosts/nixos/tiny1/services/incus.nix` |
| Bridge on `starship` | `incusbr0` `10.166.156.1/24` | `hosts/nixos/starship/incus.nix` |
| Pool `default` | `dir`, `/var/lib/incus/storage-pools/default`, SSD | host preseed |
| Pool `storage` | `dir`, `/mnt/storage/incus`, HDD | host preseed |
| Projects | `lab-default`; `lab-gpu` (tiny1) and `lab-ai` (starship) for device passthrough | host preseed |

Workloads get DHCP addresses and are addressed as `<name>.incus`, which the
bridge's dnsmasq resolves. A container uses that resolver by default; a host
that dials `*.incus` needs the bridge routed explicitly (`tiny1` does, for
Prometheus).

Inbound ports are declared in two places. Incus `proxy` devices stay explicit in
each workload's `resource.incus_instance.<name>.device` list, because a proxy
opens a host listener. The workload's `ports` list declares only the host
firewall entries; `infra/config.nix` publishes them in `_meta`, and
`hosts/common/infra-ports.nix` applies them on the workload's host. `caddy` owns
`tcp:80,443` and terminates `*.home.hyshka.com`; other workloads publish their
own ports. `samba` also declares UDP 5353 in its firewall list;
`infra/samba/host.nix` runs Avahi on `tiny1` so clients discover the
host's LAN address rather than the container's NATed one. NetBIOS is disabled.
`syncthing` publishes TCP/UDP 22000 and exposes 8384 on the bridge so
Prometheus scrapes `syncthing.incus:8384`.

## Control plane

Everything needed to deploy and recover, kept out of the CI/CD `infra/` root.

| Thing | Value | Owner |
| --- | --- | --- |
| DNS | `scadrial:53`, Quad9 DoH/DoT upstreams | `hosts/nixos/scadrial/services/adguard-home.nix` |
| TLS | `adguard.home.hyshka.com`, `auth.home.hyshka.com` on `scadrial:80,443`, per-host ACME via Cloudflare DNS | `hosts/nixos/scadrial/services/caddy.nix` |
| OIDC | `auth.home.hyshka.com`, `scadrial:1411` loopback | `hosts/nixos/scadrial/services/pocket-id.nix` |
| Backups | restic to B2 `storage-hyshka`, 03:40 | `hosts/nixos/scadrial/services/backups.nix` |
| Metrics | node exporter `scadrial:9100` and AdGuard exporter `scadrial:9618`, scraped by `tiny1` | `hosts/nixos/scadrial/services/monitoring.nix` |
| State store | SeaweedFS `tiny1:8333`, tailnet only | `hosts/nixos/tiny1/services/seaweedfs.nix` |

The AdGuard exporter logs in as the AdGuard Home web user (`admin` by default).
Its password is the sops key `adguard_exporter_password` on `scadrial`, and the
exporter's metrics name client hosts and queried domains, so its port is opened
on `tailscale0` for the whole tailnet rather than for `tiny1` alone.

Router DHCP hands out `scadrial` and a public resolver. The second server keeps
browsing alive while `scadrial` is down; it cannot answer `*.home.hyshka.com`.

## DNS names

The `hyshka.com` zone lives on Cloudflare and is edited by hand
One wildcard carries every name; explicit records move individual labels off it.

| Record | Target | Notes |
| --- | --- | --- |
| `*.home.hyshka.com` | `tiny1` tailnet address | default for every name |
| `auth.home.hyshka.com` | `scadrial` tailnet address | overrides the wildcard |
| `adguard.home.hyshka.com` | `scadrial` tailnet address | overrides the wildcard |

Cloudflare resolves the most specific name, so a record for one label leaves the
rest on `tiny1`.

Certificates do not depend on these records. Caddy proves control with a
`_acme-challenge` TXT record through the Cloudflare API, so a host holds a valid
certificate before any traffic moves and the A record stays the real cutover.

`tiny1`'s wildcard vhost ends in `abort`, so a name that resolves there but has
no handler gets no response at all.
