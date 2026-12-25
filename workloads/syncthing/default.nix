{
  workloads.syncthing = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    ports = [
      { port = 22000; }
      {
        port = 22000;
        protocol = "udp";
      }
    ];
  };

  resource.incus_instance.syncthing = {
    depends_on = [ "incus_storage_volume.syncthing-persist" ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "syncthing-persist";
          path = "/persist";
        };
      }
      {
        name = "hyshka";
        type = "disk";
        properties = {
          source = "/mnt/storage/hyshka";
          path = "/mnt/storage/hyshka";
        };
      }
      {
        name = "tcp";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:22000";
          connect = "tcp:127.0.0.1:22000";
        };
      }
      {
        name = "udp";
        type = "proxy";
        properties = {
          listen = "udp:0.0.0.0:22000";
          connect = "udp:127.0.0.1:22000";
        };
      }
    ];
  };

  resource.incus_storage_volume."syncthing-persist" = {
    name = "syncthing-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
