{
  lib,
  inputs,
  ...
}:
let
  system = "x86_64-linux";
  platform = import ../platform.nix;
  contract = import ./contract.nix;

  baseModule = name: kind: {
    imports =
      lib.optional (kind == "container") ./container.nix
      ++ lib.optional (kind == "virtual-machine") ./virtual-machine.nix;
    networking.hostName = name;
  };

  build =
    name: workload: workloadMetadata:
    lib.nixosSystem {
      inherit system;
      modules = [
        (baseModule name (contract.nixosKind workload.runtime))
        workload.nixos.configuration
        ({ config, ... }: {
          assertions = [
            {
              assertion = !config.services.openssh.enable;
              message = "workload ${name} must disable sshd";
            }
            {
              assertion = config.nix.enable;
              message = "workload ${name} must enable nix";
            }
            {
              assertion = config.system.switch.enable;
              message = "workload ${name} must enable system switch";
            }
            {
              assertion = config.system.disableInstallerTools;
              message = "workload ${name} must disable installer tools";
            }
            {
              assertion = !config.system.tools.nixos-rebuild.enable;
              message = "workload ${name} must disable nixos-rebuild";
            }
            {
              assertion = config.system.healthcheck.command != null;
              message = "workload ${name} must set system.healthcheck.command";
            }
            {
              assertion =
                !(builtins.elem 22 config.networking.firewall.allowedTCPPorts)
                && !(builtins.any (
                  range: range.from <= 22 && 22 <= range.to
                ) config.networking.firewall.allowedTCPPortRanges);
              message = "workload ${name} must not open TCP port 22";
            }
            {
              assertion = config.sops.age.keyFile == platform.sopsKeyPath;
              message = "workload ${name} must set sops.age.keyFile to ${platform.sopsKeyPath}";
            }
          ];
        })
        { nixpkgs.overlays = builtins.attrValues (import ../overlays { inherit inputs; }); }
      ];
      specialArgs = {
        inherit inputs;
        inherit workloadMetadata;
        workloadRemote = workload.remote;
        workloadProject = workload.project or "lab-default";
      };
    };
in
{
  units =
    {
      workloads ? { },
      workloadMetadata ? { },
    }:
    lib.mapAttrs
      (
        name: workload:
        let
          nixos = build name workload workloadMetadata;
        in
        {
          system = nixos // {
            __toString = _: nixos.config.system.build.toplevel.drvPath;
          };
          toplevel = nixos.config.system.build.toplevel;
        }
      )
      (
        lib.filterAttrs (
          _: workload: contract.isClosure workload && (workload.nixos or null) != null
        ) workloads
      );
}
