{
  workloads.caddy-starship = {
    runtime = "nixos-container";
    remote = "starship";
    nixos.configuration = ./configuration.nix;
    ports = [
      {
        port = 80;
        interfaces = [ "tailscale0" ];
      }
      {
        port = 443;
        interfaces = [ "tailscale0" ];
      }
      {
        port = 2019;
        interfaces = [ "lo" ];
      }
    ];
  };

  resource.incus_instance.caddy-starship = {
    depends_on = [ "incus_storage_volume.caddy-starship-persist" ];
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
          source = "caddy-starship-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."caddy-starship-persist" = {
    name = "caddy-starship-persist";
    pool = "default";
    project = "lab-default";
    remote = "starship";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
