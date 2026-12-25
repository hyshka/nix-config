{
  workloads.paperless = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes.paperless.port = 28981;
  };

  resource.incus_instance.paperless = {
    depends_on = [
      "incus_storage_volume.paperless_data"
      "incus_storage_volume.paperless-persist"
    ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "paperless-persist";
          path = "/persist";
        };
      }
      {
        name = "data";
        type = "disk";
        properties = {
          pool = "default";
          source = "paperless_data";
          path = "/var/lib/paperless";
        };
      }
      {
        name = "media";
        type = "disk";
        properties = {
          pool = "default";
          source = "paperless-media";
          path = "/mnt/paperless-media";
        };
      }
      {
        name = "export";
        type = "disk";
        properties = {
          pool = "default";
          source = "paperless-export";
          path = "/mnt/paperless-export";
        };
      }
    ];
  };

  resource.incus_storage_volume."paperless_data" = {
    name = "paperless_data";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."paperless-media" = {
    name = "paperless-media";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."paperless-export" = {
    name = "paperless-export";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."paperless-persist" = {
    name = "paperless-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
