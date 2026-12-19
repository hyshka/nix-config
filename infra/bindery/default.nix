{
  resource.incus_instance.bindery = {
    name = "bindery";
    project = "lab-default";
    remote = "tiny1";
    type = "container";
    image = "oci-github:vavallee/bindery:v1.56.0@sha256:fd8c42389fc2f3d00da8773adacc3589e8987962983f266cb9a50a363c92f1ad";
    depends_on = [ "incus_storage_volume.bindery-config" ];
    config = {
      "raw.idmap" = "uid 999 999\ngid 13000 13000";
      "oci.uid" = "999";
      "oci.gid" = "13000";
      "boot.autorestart" = "true";
      "environment.TZ" = "America/Edmonton";
      "environment.BINDERY_PUID" = "999";
      "environment.BINDERY_PGID" = "13000";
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
    config."security.shifted" = "true";
    config."initial.uid" = "999";
    config."initial.gid" = "13000";
    config."initial.mode" = "0750";
    lifecycle.prevent_destroy = true;
  };
}
