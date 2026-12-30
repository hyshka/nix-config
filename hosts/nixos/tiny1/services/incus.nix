{
  config,
  lib,
  pkgs,
  ...
}:
let
  platform = import ../../../../platform.nix;
  incusIds = import ../incus-ids.nix;
  hostFacts = platform.hosts.tiny1;
  inherit (hostFacts) bridge;
in
{
  imports = [
    ../../common/incus-ci.nix
    ../../common/incus-metrics.nix
    ../../../common/infra-ports.nix
  ];

  # References
  # - https://github.com/viperML/dotfiles/blob/5002378af7d3e1f898b2eac9ff80ef9512d68587/modules/nixos/incus.nix#L45

  environment.systemPackages = [ pkgs.incus ]; # provides incus-migrate, etc.
  virtualisation.incus = {
    enable = true;
    package = pkgs.incus; # use latest instead of LTS
    ui.enable = true;
    # Platform resources live here, not in infra: nix-config owns the host, tofu owns the workloads.
    # Re-applied on every boot; existing entities merge; removed entries are retained.
    preseed = {
      projects = [
        {
          name = "lab-default";
          config = {
            restricted = "true";
            "restricted.storage-pools.access" = "default";
            "features.images" = "true"; # own image namespace
            "features.profiles" = "true"; # required
            "features.networks" = "false"; # share the default project's networks

            "restricted.containers.nesting" = "allow";
            "restricted.idmap.uid" = incusIds.idmapAllowlists.lab-default.uid;
            "restricted.idmap.gid" = incusIds.idmapAllowlists.lab-default.gid;
            "restricted.devices.disk" = "allow";
            "restricted.devices.disk.paths" = "/mnt/storage/mediacenter,/mnt/storage/hyshka";
            "restricted.devices.proxy" = "allow"; # instance: forgejo's ssh proxy
          };
        }
        {
          name = "lab-gpu";
          config = {
            restricted = "true";
            "restricted.storage-pools.access" = "default";
            "features.images" = "true";
            "features.profiles" = "true";
            "features.networks" = "false";

            "restricted.containers.nesting" = "block";
            "restricted.idmap.uid" = incusIds.idmapAllowlists.lab-gpu.uid;
            "restricted.idmap.gid" = incusIds.idmapAllowlists.lab-gpu.gid;
            "restricted.devices.disk" = "allow";
            "restricted.devices.disk.paths" = "/mnt/storage/mediacenter,/mnt/storage/immich";
            "restricted.devices.gpu" = "allow";
          };
        }
      ];

      config = {
        "core.https_address" = ":8443";
        "core.metrics_address" = "127.0.0.1:8444";
        "core.metrics_authentication" = "true";
        "logging.loki01.target.type" = "loki";
        "logging.loki01.target.address" = "http://127.0.0.1:3030";
        "logging.loki01.target.instance" = "tiny1";
        "logging.loki01.target.labels" = "level,action";
        "logging.loki01.types" = "lifecycle,logging";
        "oidc.client.id" = "e8b1278a-ef80-45d7-844a-2712342e7471";
        "oidc.issuer" = "https://auth.home.hyshka.com";
        "oidc.scopes" = "openid,email,profile";
      };
      networks = [
        {
          inherit (bridge) name;
          project = "default";
          type = "bridge";
          description = "Bridge for NixOS LXC containers";
          config = {
            "ipv4.address" = bridge.ipv4;
            "ipv4.nat" = "true";
            "ipv6.address" = "fd42:336e:13ec:f27d::1/64";
            "ipv6.nat" = "true";
          };
        }
      ];

      storage_pools = lib.mapAttrsToList (name: pool: {
        inherit name;
        inherit (pool) driver description;
        config = {
          inherit (pool) source;
        }
        // lib.optionalAttrs (pool ? size) {
          inherit (pool) size;
        };
      }) hostFacts.pools;

      profiles = lib.concatLists (
        lib.mapAttrsToList (
          project: projectFacts:
          map (name: {
            inherit name project;
            description =
              if name == "nixos-container" then
                "Standard profile for NixOS LXC containers"
              else
                "Default profile for ${project} workloads";
            devices = {
              eth0 = {
                type = "nic";
                network = bridge.name;
              };
              root = {
                type = "disk";
                path = "/";
                pool = "default";
              };
            };
          }) projectFacts.profiles
        ) hostFacts.projects
      );
    };
  };

  services.resolved.settings.Resolve = {
    DNS = [ bridge.gateway ];
    Domains = [ "~incus" ];
  };

  networking.nftables.enable = true;
  boot.kernel.sysctl."net.ipv4.ip_forward" = 1; # normally incusd sets this, but something in nixos reset it
  users.groups."incus-admin".members = config.users.groups."wheel".members;
  # Incus remote access
  networking.firewall.allowedTCPPorts = [ 8443 ];
  # Enable networking rules after initialization
  # Allowing the entire interface _should_ be safe as incus has its own firewall
  networking.firewall.trustedInterfaces = [ bridge.name ];

  users.users.root = {
    inherit (incusIds) subUidRanges subGidRanges;
  };

  # Temp fix for "Failed getting os.UserHomeDir(): $HOME is not defined"
  # https://github.com/lxc/incus/issues/2439
  systemd.services.incus.environment = {
    HOME = "/var/lib/incus";
  };
}
