{ lib, ... }:
let
  environment = {
    TZ = "America/Edmonton";
    BINDERY_PUID = "999";
    BINDERY_PGID = "13000";
    BINDERY_DOWNLOAD_DIR = "/data/downloads";
    BINDERY_LIBRARY_DIR = "/data/media/books";
    BINDERY_AUDIOBOOK_DIR = "/data/media/audiobooks";
    BINDERY_DIR_MODE = "inherit";
  };
in
{
  resource.incus_instance.bindery = {
    name = "bindery";
    project = "lab-default";
    remote = "tiny1";
    type = "container";
    image = "oci-github:vavallee/bindery:v1.4.2@sha256:e47b2024d121bc35acb88229dc1299a7e535020671f868b47f50cc4da24f7a32";
    depends_on = [ "incus_storage_volume.bindery-config" ];
    config = {
      "raw.idmap" = "uid 999 999\ngid 13000 13000";
      "oci.uid" = "999";
      "oci.gid" = "13000";
      "boot.autorestart" = "true";
    }
    // lib.mapAttrs' (name: value: lib.nameValuePair "environment.${name}" value) environment;
    device = [
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "bindery-config";
          path = "/config";
        };
      }
      {
        name = "data";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter";
          path = "/data";
        };
      }
    ];
  };

  resource.incus_storage_volume."bindery-config" = {
    name = "bindery-config";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    config."initial.uid" = "999";
    config."initial.gid" = "13000";
    config."initial.mode" = "0750";
    lifecycle.prevent_destroy = true;
  };
}
