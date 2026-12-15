{ inputs, ... }:
let
  sops = inputs.nixpkgs.legacyPackages.x86_64-linux.pkgsStatic.sops;
in
{
  resource.incus_storage_volume."oci-tools-sops" = {
    name = "oci-tools-sops";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    file = [
      {
        source_path = builtins.unsafeDiscardStringContext "${sops}/bin/sops";
        target_path = "/sops";
        mode = "0755";
      }
    ];
  };
}
