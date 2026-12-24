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

  inherit (config) nixosImages;
  instances = config.resource.incus_instance or { };
  inherit (config) workloadPorts;
  inherit (config) workloadRoutes;
  storageVolumes = config.resource.incus_storage_volume or { };

  workloadMetadata = project.workloadMetadata { inherit instances workloadRoutes; };
  exposedPorts = project.exposedPorts { inherit instances nixosImages workloadPorts; };
  upgradeTiers = project.upgradeTiers { inherit nixosImages; };

  inherit (resources) incusBaseImageResources;
  incusUnits = (import ./units.nix { inherit lib inputs; }).units {
    inherit nixosImages workloadMetadata;
  };

  allViolations = validate.allViolations {
    inherit
      instances
      nixosImages
      workloadPorts
      workloadRoutes
      storageVolumes
      workloadMetadata
      ;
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
    resource.incus_instance = resources.nixosInstances { inherit nixosImages; };
  };
}
