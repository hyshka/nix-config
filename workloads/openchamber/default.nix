{
  workloads.openchamber = {
    runtime = "nixos-container";
    remote = "starship";
    profile = null;
    nixos.configuration = ./configuration.nix;
    routes.openchamber.port = 3000;
  };

  resource.incus_instance.openchamber = {
    depends_on = [ "incus_storage_volume.openchamber-persist" ];
    config."security.nesting" = "true";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "openchamber-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."openchamber-persist" = {
    remote = "starship";
    name = "openchamber-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
