{
  nixosImages.silverbullet = {
    configuration = ./configuration.nix;
  };

  resource.incus_instance.silverbullet = {
    depends_on = [
      "incus_storage_volume.silverbullet_data"
      "incus_storage_volume.silverbullet-persist"
    ];
    config."security.nesting" = "true";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet-persist";
          path = "/persist";
        };
      }
      {
        name = "space";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet_data";
          path = "/var/lib/silverbullet";
        };
      }
    ];
  };

  resource.incus_storage_volume."silverbullet_data" = {
    name = "silverbullet_data";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };

  resource.incus_storage_volume."silverbullet-persist" = {
    name = "silverbullet-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
