{ lib }:
let
  platform = import ../platform.nix;
  hostRegistry = import ../hosts/registry.nix;
  contract = import ./contract.nix;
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

  contractInstances =
    {
      workloads ? { },
    }:
    lib.mapAttrs (
      name: workload:
      let
        isClosure = contract.isClosure workload;
        remote = workload.remote or "tiny1";
        project = workload.project or "lab-default";
        profile = workload.profile or null;
        oci = workload.oci or null;
        kind = contract.nixosKind workload.runtime;
        baseKey = "${remote}/${project}/${kind}";
        baseResource = incusBaseImageResources.${baseKey} or null;
        closureAttrs = lib.optionalAttrs isClosure (
          {
            type = lib.mkDefault kind;
            image = "nixos/base/${kind}";
            lifecycle.ignore_changes = [ "image" ];
          }
          // lib.optionalAttrs (baseResource != null) {
            depends_on = [ baseResource ];
          }
        );
        ociAttrs = lib.optionalAttrs (!isClosure && oci != null) (
          {
            inherit (oci) image;
          }
          // lib.optionalAttrs (oci.type != null) {
            type = lib.mkDefault oci.type;
          }
        );
        profileAttrs = lib.optionalAttrs (profile != null) {
          profiles = [ profile ];
        };
      in
      {
        inherit name;
        inherit remote project;
      }
      // closureAttrs
      // ociAttrs
      // profileAttrs
    ) workloads;
}
