{
  workloads.openchamber = {
    runtime = "nixos-container";
    remote = "starship";
    profile = null;
    nixos.configuration = ./configuration.nix;
    ports = [
      {
        port = 8888;
        interfaces = [ "lo" ];
      }
    ];
  };

  resource.incus_instance.openchamber = {
    depends_on = [ "incus_storage_volume.openchamber-persist" ];
    config."security.nesting" = "true";
    device = [
      {
        name = "web";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:8888";
          connect = "tcp:127.0.0.1:3000";
        };
      }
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
