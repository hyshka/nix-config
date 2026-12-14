{
  resource.incus_instance.bindery = {
    name = "bindery";
    project = "lab-default";
    remote = "tiny1";
    type = "container";
    image = "oci-github:vavallee/bindery:v1.4.2@sha256:e47b2024d121bc35acb88229dc1299a7e535020671f868b47f50cc4da24f7a32";
    depends_on = [ "incus_storage_volume.bindery-config" ];
    config."raw.idmap" = "uid 999 999\ngid 13000 13000";
    config."oci.uid" = "999";
    config."oci.gid" = "13000";
    config."boot.autorestart" = "true";
    config."environment.TZ" = "America/Edmonton";
    config."environment.BINDERY_PUID" = "999";
    config."environment.BINDERY_PGID" = "13000";
    config."environment.BINDERY_DOWNLOAD_DIR" = "/data/downloads";
    config."environment.BINDERY_LIBRARY_DIR" = "/data/media/books";
    config."environment.BINDERY_AUDIOBOOK_DIR" = "/data/media/audiobooks";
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
