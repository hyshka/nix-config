{ lib }:
let
  platform = import ../platform.nix;
  hostRegistry = import ../hosts/registry.nix;
  inherit (platform) baseTargets;

  baseImageLabel = target: "base-${target.kind}-${target.remote}-${target.project}";

  baseImageResources = lib.listToAttrs (
    map (
      target:
      let
        label = baseImageLabel target;
        system = hostRegistry.${target.remote}.system;
      in
      {
        name = label;
        value = {
          inherit (target) remote project;
          source_file = {
            data_path = "\${var.base_image_files[\"${system}/${target.kind}\"].data_path}";
            metadata_path = "\${var.base_image_files[\"${system}/${target.kind}\"].metadata_path}";
          };
          alias = [ { name = "nixos/base/${target.kind}"; } ];
        };
      }
    ) baseTargets
  );

  incusBaseImageResources = lib.listToAttrs (
    map (target: {
      name = "${target.remote}/${target.project}/${target.kind}";
      value = "incus_image.${baseImageLabel target}";
    }) baseTargets
  );
in
{
  inherit
    baseTargets
    baseImageLabel
    baseImageResources
    incusBaseImageResources
    ;

  nixosInstances =
    {
      nixosImages ? { },
    }:
    lib.mapAttrs (
      name: c:
      let
        baseKey = "${c.remote}/${c.project}/${c.kind}";
        baseResource = incusBaseImageResources.${baseKey} or null;
      in
      {
        inherit name;
        inherit (c) remote;
        inherit (c) project;
        type = lib.mkDefault c.kind;
        image = "nixos/base/${c.kind}";
        lifecycle.ignore_changes = [ "image" ];
      }
      // lib.optionalAttrs (baseResource != null) {
        depends_on = [ baseResource ];
      }
      // lib.optionalAttrs (c.kind == "container" && (c.remote == "tiny1" || c.project == "lab-ai")) {
        profiles = [ "nixos-container" ];
      }
    ) nixosImages;
}
