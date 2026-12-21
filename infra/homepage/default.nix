{
  workloadRoutes.homepage.dashboard.port = 8082;

  nixosImages.homepage = {
    configuration = ./configuration.nix;
  };

  resource.incus_instance.homepage = {
    depends_on = [ "incus_storage_volume.homepage-persist" ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "homepage-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."homepage-persist" = {
    name = "homepage-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
