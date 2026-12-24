{ lib }:
let
  inherit ((import ./validate.nix { inherit lib; })) portType;
  defaultProject = "lab-default";

  routeType = lib.types.submodule {
    options.port = lib.mkOption {
      type = lib.types.port;
      description = "HTTP port the workload listens on inside the local Incus bridge.";
    };
  };

  workloadType = lib.types.submodule {
    options = {
      runtime = lib.mkOption {
        type = lib.types.enum [
          "nixos-container"
          "nixos-vm"
          "oci"
        ];
        description = "How the workload runs: a generated NixOS container, a generated NixOS virtual machine, or an apply-time OCI image.";
      };
      remote = lib.mkOption {
        type = lib.types.str;
        default = "tiny1";
        description = "Incus remote that hosts the workload.";
      };
      project = lib.mkOption {
        type = lib.types.str;
        default = defaultProject;
        description = "Incus project that owns the workload.";
      };
      ports = lib.mkOption {
        type = lib.types.listOf portType;
        default = [ ];
        description = "Host firewall ports for services this workload publishes.";
      };
      routes = lib.mkOption {
        type = lib.types.attrsOf routeType;
        default = { };
        description = "HTTP routes this workload exposes through the host Caddy ingress, keyed by DNS label.";
      };
      profile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Incus profile the generated instance claims. Null omits the profiles attribute so the project default applies.";
      };
      tier = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.enum [
            "default"
            "critical"
            "hold"
          ]
        );
        default = null;
        description = "CI activation tier. Null and default activate in the default tier; hold keeps the workload out of every tier.";
      };
      nixos = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.submodule {
            options.configuration = lib.mkOption {
              type = lib.types.deferredModule;
              description = "NixOS module for this workload. Can be a path or an inline module.";
            };
          }
        );
        default = null;
        description = "NixOS closure settings for nixos-container and nixos-vm workloads.";
      };
      oci = lib.mkOption {
        type = lib.types.nullOr (
          lib.types.submodule {
            options = {
              image = lib.mkOption {
                type = lib.types.str;
                description = "OCI image reference, pinned by tag or digest.";
              };
              type = lib.mkOption {
                type = lib.types.nullOr (
                  lib.types.enum [
                    "container"
                    "virtual-machine"
                  ]
                );
                default = null;
                description = "Incus instance type for the OCI image. Null leaves the provider default.";
              };
            };
          }
        );
        default = null;
        description = "OCI image settings for apply-time workloads.";
      };
    };
  };
in
{
  workloads = lib.mkOption {
    default = { };
    description = "Typed workload contract, one entry per workload.";
    type = lib.types.attrsOf workloadType;
  };

  workloadPorts = lib.mkOption {
    default = { };
    description = "Host firewall ports for OCI workloads, keyed by workload. Also declares their proxy listen ports for validation.";
    type = lib.types.attrsOf (lib.types.listOf portType);
  };

  workloadRoutes = lib.mkOption {
    default = { };
    description = "HTTP routes exposed by each OCI workload through the host Caddy ingress, keyed by workload and DNS label.";
    type = lib.types.attrsOf (lib.types.attrsOf routeType);
  };
}
