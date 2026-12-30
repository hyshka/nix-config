{
  config,
  lib,
  pkgs,
  ...
}:
let
  platform = import ../../../platform.nix;
  hostFacts = platform.hosts.starship;
  inherit (hostFacts) bridge;
in
{
  imports = [
    ../common/incus-ci.nix
    ../common/incus-metrics.nix
    ../../common/infra-ports.nix
  ];

  environment.systemPackages = [ pkgs.incus ];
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
            "restricted.devices.disk" = "managed";
            "restricted.devices.proxy" = "allow";
          };
        }
        {
          name = "lab-ai";
          config = {
            restricted = "true";
            "restricted.storage-pools.access" = "default";
            "features.images" = "true";
            "features.profiles" = "true";
            "features.networks" = "false";

            "restricted.containers.nesting" = "block";
            "restricted.devices.disk" = "managed";
            "restricted.devices.proxy" = "allow";
            "restricted.devices.gpu" = "allow";
            "restricted.devices.unix-char" = "allow";
          };
        }
      ];

      config = {
        "core.https_address" = ":8443";
        "core.metrics_address" = "0.0.0.0:8444";
        "core.metrics_authentication" = "true";
        "logging.loki01.target.type" = "loki";
        "logging.loki01.target.address" = "http://tiny1.tail7dfc7.ts.net:3030";
        "logging.loki01.target.instance" = "starship";
        "logging.loki01.target.labels" = "level,action";
        "logging.loki01.types" = "lifecycle,logging";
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
            "ipv6.address" = "fd42:6d20:ae61:7455::1/64";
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

  networking.nftables.enable = true;
  users.groups."incus-admin".members = config.users.groups."wheel".members;
  # Incus remote access
  networking.firewall.allowedTCPPorts = [
    8443
    8444
  ];
  # Enable networking rules after initialization
  # Allowing the entire interface _should_ be safe as incus has its own firewall
  networking.firewall.trustedInterfaces = [ bridge.name ];
}
