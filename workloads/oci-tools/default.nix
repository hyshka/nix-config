{ inputs, lib, ... }:
let
  sops = inputs.nixpkgs.legacyPackages.x86_64-linux.pkgsStatic.sops;
  busybox = inputs.nixpkgs.legacyPackages.x86_64-linux.pkgsStatic.busybox;
in
{
  resource.incus_storage_volume."oci-tools-sops" = {
    name = "oci-tools-sops";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    file = [
      {
        source_path = lib.getExe sops;
        target_path = "/sops";
        mode = "0755";
      }
      {
        source_path = lib.getExe busybox;
        target_path = "/sh";
        mode = "0755";
      }
    ];
  };
}
