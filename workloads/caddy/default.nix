{
  workloads.caddy = {
    runtime = "nixos-container";
    profile = "nixos-container";
    tier = "critical";
    nixos.configuration = ./configuration.nix;
    ports = [
      { port = 80; }
      { port = 443; }
      {
        port = 2019;
        interfaces = [ "lo" ];
      }
    ];
  };

  resource.incus_instance.caddy = {
    depends_on = [ "incus_storage_volume.caddy-persist" ];
    device = [
      {
        name = "http";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:80,443";
          connect = "tcp:127.0.0.1:80,443";
        };
      }
      {
        name = "admin";
        type = "proxy";
        properties = {
          listen = "tcp:127.0.0.1:2019";
          connect = "tcp:127.0.0.1:2019";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "caddy-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."caddy-persist" = {
    name = "caddy-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
