{
  inputs,
  lib,
  config,
  ...
}:
let
  folders = lib.attrNames (
    lib.filterAttrs (
      name: type: type == "directory" && builtins.pathExists (./. + "/${name}/default.nix")
    ) (builtins.readDir ./.)
  );

  resources = import ./resources.nix { inherit lib; };
  project = import ./project.nix { inherit lib; };
  validate = import ./validate.nix { inherit lib; };
  tofu = import ./tofu.nix { inherit lib; };

  inherit (config) workloads;
  instances = config.resource.incus_instance or { };
  storageVolumes = config.resource.incus_storage_volume or { };

  workloadMetadata = project.workloadMetadata { inherit workloads; };
  exposedPorts = project.exposedPorts { inherit workloads; };
  upgradeTiers = project.upgradeTiers { inherit workloads; };

  inherit (resources) incusBaseImageResources;
  incusUnits = (import ./units.nix { inherit lib inputs; }).units {
    inherit workloads workloadMetadata;
  };

  allViolations = validate.allViolations {
    inherit
      instances
      workloads
      storageVolumes
      workloadMetadata
      upgradeTiers
      ;
    resources = config.resource or { };
    images = config.resource.incus_image or { };
  };

  unitAssertions = map (message: {
    assertion = false;
    inherit message;
  }) allViolations;

  checkedMeta = lib.asserts.checkAssertWarn unitAssertions [ ] {
    inherit
      incusUnits
      exposedPorts
      workloadMetadata
      incusBaseImageResources
      upgradeTiers
      ;
  };
in
{
  imports = map (name: ./. + "/${name}") folders;

  options = import ./schema.nix { inherit lib; };

  config = tofu // {
    _meta = checkedMeta;
    assertions = unitAssertions;

    resource.incus_image = resources.baseImageResources;
    resource.incus_instance = resources.contractInstances { inherit workloads; };
  };
}
