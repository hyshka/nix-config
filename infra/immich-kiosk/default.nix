{
  workloadRoutes.immich-kiosk.immich-kiosk.port = 3000;

  nixosImages.immich-kiosk = {
    configuration = ./configuration.nix;
  };

  resource.incus_instance.immich-kiosk = {
    depends_on = [ "incus_storage_volume.immich-kiosk-persist" ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "immich-kiosk-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."immich-kiosk-persist" = {
    name = "immich-kiosk-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
