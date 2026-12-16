{ inputs, lib, ... }:
let
  sops = inputs.nixpkgs.legacyPackages.x86_64-linux.pkgsStatic.sops;
in
{
  resource.incus_storage_volume."oci-tools-sops" = {
    name = "oci-tools-sops";
    pool = "default";
    project = "lab-default";
    lifecycle.prevent_destroy = true;
    file = [
      {
        source_path = builtins.unsafeDiscardStringContext (lib.getExe sops);
        target_path = "/sops";
        mode = "0755";
      }
    ];
  };
}
