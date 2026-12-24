{
  config,
  pkgs,
  ...
}:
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
      };
      networks = [
        {
          name = "incusbr0";
          project = "default";
          type = "bridge";
          description = "Bridge for NixOS LXC containers";
          config = {
            "ipv4.address" = "10.166.156.1/24";
            "ipv4.nat" = "true";
            "ipv6.address" = "fd42:6d20:ae61:7455::1/64";
            "ipv6.nat" = "true";
          };
        }
      ];

      storage_pools = [
        {
          name = "default";
          driver = "dir";
          description = "SSD-backed storage for databases and container state";
          config.source = "/var/lib/incus/storage-pools/default";
        }
      ];

      profiles = [
        {
          name = "default";
          project = "lab-default";
          description = "Default profile for lab-default workloads";
          devices = {
            eth0 = {
              type = "nic";
              network = "incusbr0";
            };
            root = {
              type = "disk";
              path = "/";
              pool = "default";
            };
          };
        }
        {
          name = "nixos-container";
          project = "lab-ai";
          description = "Standard profile for NixOS LXC containers";
          devices = {
            eth0 = {
              type = "nic";
              network = "incusbr0";
            };
            root = {
              type = "disk";
              path = "/";
              pool = "default";
            };
          };
        }
      ];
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
  networking.firewall.trustedInterfaces = [ "incusbr0" ];
}
