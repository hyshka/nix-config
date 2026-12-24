{ inputs, ... }:
let
  configFile = inputs.nixpkgs.legacyPackages.x86_64-linux.writeText "decluttarr.yaml" (
    builtins.readFile ./decluttarr.yaml
  );
in
{
  workloads.decluttarr = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    oci.image = "oci-github:manimatter/decluttarr:v2.2.0@sha256:fd3dc206c17df32190cda1bed2ef3ee1cb9726bd108aa7e97e83e47cb3e72d78";
  };

  resource.incus_instance.decluttarr = {
    config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
    config."environment.TZ" = "America/Edmonton";
    config."oci.entrypoint" =
      "/tools/sops exec-env /persist/etc/sops/decluttarr.yaml " + ''"python main.py"'';
    config."boot.autorestart" = "true";
    depends_on = [
      "incus_storage_volume.decluttarr-config"
      "incus_storage_volume.decluttarr-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "decluttarr-config";
          path = "/app/config";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "decluttarr-persist";
          path = "/persist";
          readonly = "true";
        };
      }
      {
        name = "tools";
        type = "disk";
        properties = {
          pool = "default";
          source = "oci-tools-sops";
          path = "/tools";
          readonly = "true";
        };
      }
    ];
  };

  resource.incus_storage_volume."decluttarr-config" = {
    name = "decluttarr-config";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    file = [
      {
        source_path = "${configFile}";
        target_path = "/config.yaml";
        mode = "0644";
      }
    ];
  };

  resource.incus_storage_volume."decluttarr-persist" = {
    name = "decluttarr-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
