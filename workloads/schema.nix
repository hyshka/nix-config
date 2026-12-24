{ lib }:
let
  inherit ((import ./validate.nix { inherit lib; })) portType;
  defaultProject = "lab-default";
in
{
  nixosImages = lib.mkOption {
    default = { };
    description = "Generated NixOS workloads, each with a base-image-backed instance.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          configuration = lib.mkOption {
            type = lib.types.deferredModule;
            description = "NixOS module for this workload. Can be a path or an inline module.";
          };
          kind = lib.mkOption {
            type = lib.types.enum [
              "container"
              "virtual-machine"
            ];
            default = "container";
          };
          remote = lib.mkOption {
            type = lib.types.str;
            default = "tiny1";
          };
          project = lib.mkOption {
            type = lib.types.str;
            default = defaultProject;
          };
          ports = lib.mkOption {
            description = "Host firewall ports for services this workload publishes.";
            type = lib.types.listOf portType;
            default = [ ];
          };
          critical = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          hold = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
        };
      }
    );
  };

  workloadPorts = lib.mkOption {
    default = { };
    description = "Host firewall ports for OCI workloads, keyed by workload. Also declares their proxy listen ports for validation.";
    type = lib.types.attrsOf (lib.types.listOf portType);
  };

  workloadRoutes = lib.mkOption {
    default = { };
    description = "HTTP routes exposed by each workload through the host Caddy ingress, keyed by workload and DNS label.";
    type = lib.types.attrsOf (
      lib.types.attrsOf (
        lib.types.submodule {
          options.port = lib.mkOption {
            type = lib.types.port;
            description = "HTTP port the workload listens on inside the local Incus bridge.";
          };
        }
      )
    );
  };
}
