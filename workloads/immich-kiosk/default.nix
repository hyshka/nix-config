{ inputs, ... }:
let
  configFile = inputs.nixpkgs.legacyPackages.x86_64-linux.writeText "immich-kiosk.yaml" (
    builtins.readFile ./config.yaml
  );
in
{
  workloads."immich-kiosk" = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    routes.immich-kiosk.port = 3000;
    oci.image = "oci-github:damongolding/immich-kiosk:0.48.1@sha256:1ab6dde5900d73a71e5385f1d9b970d77dd3e96015d0a22ddd078b4b292122a1";
  };

  resource.incus_instance."immich-kiosk" = {
    config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
    config."environment.TZ" = "America/Edmonton";
    config."oci.uid" = "65532";
    config."oci.gid" = "65532";
    config."oci.entrypoint" = "/tools/sops exec-env /persist/etc/sops/immich-kiosk.yaml /kiosk";
    config."boot.autorestart" = "true";
    depends_on = [
      "incus_storage_volume.immich-kiosk-config"
      "incus_storage_volume.immich-kiosk-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "immich-kiosk-config";
          path = "/config";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "immich-kiosk-persist";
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
      {
        name = "bin";
        type = "disk";
        properties = {
          pool = "default";
          source = "oci-tools-sops";
          path = "/usr/bin";
          readonly = "true";
        };
      }
    ];
  };

  resource.incus_storage_volume."immich-kiosk-config" = {
    name = "immich-kiosk-config";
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

  resource.incus_storage_volume."immich-kiosk-persist" = {
    name = "immich-kiosk-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
