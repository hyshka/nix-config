let
  platform = import ../../platform.nix;
in
{
  workloads.bindery = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    routes.bindery.port = 8787;
    oci = {
      image = "oci-github:vavallee/bindery:v1.57.0@sha256:6f07142bec247e27bcbfb764e3f10068f13ba80a879791e3119550e062fd247a";
      type = "container";
    };
  };

  resource.incus_instance.bindery = {
    depends_on = [ "incus_storage_volume.bindery-config" ];
    config = {
      "raw.idmap" =
        "uid 999 999\ngid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
      "oci.uid" = "999";
      "oci.gid" = toString platform.ids.mediaGid;
      "boot.autorestart" = "true";
      "environment.TZ" = "America/Edmonton";
      "environment.BINDERY_PUID" = "999";
      "environment.BINDERY_PGID" = toString platform.ids.mediaGid;
      "environment.BINDERY_DOWNLOAD_DIR" = "/data/downloads";
      "environment.BINDERY_LIBRARY_DIR" = "/data/media/books";
      "environment.BINDERY_AUDIOBOOK_DIR" = "/data/media/audiobooks";
      "environment.BINDERY_DIR_MODE" = "inherit";
    };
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
    remote = "tiny1";
    config."security.shifted" = "true";
    config."initial.uid" = "999";
    config."initial.gid" = toString platform.ids.mediaGid;
    config."initial.mode" = "0750";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
