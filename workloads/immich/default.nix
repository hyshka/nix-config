{
  workloads.immich = {
    runtime = "nixos-container";
    project = "lab-gpu";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes.immich.port = 2283;
  };

  resource.incus_instance.immich = {
    depends_on = [
      "incus_storage_volume.immich_db"
      "incus_storage_volume.immich-persist"
    ];
    config."raw.idmap" = "both 999 999";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "immich-persist";
          path = "/persist";
        };
      }
      {
        name = "db";
        type = "disk";
        properties = {
          pool = "default";
          source = "immich_db";
          path = "/var/lib/postgresql";
        };
      }
      {
        name = "media";
        type = "disk";
        properties = {
          source = "/mnt/storage/immich";
          path = "/mnt/storage/immich/";
        };
      }
      {
        name = "gpu";
        type = "gpu";
        properties = {
          gid = "303";
        };
      }
    ];
  };

  resource.incus_storage_volume."immich_db" = {
    name = "immich_db";
    pool = "default";
    project = "lab-gpu";
    remote = "tiny1";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."immich-persist" = {
    name = "immich-persist";
    pool = "default";
    project = "lab-gpu";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
