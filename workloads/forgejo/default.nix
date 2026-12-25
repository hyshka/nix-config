{
  workloads.forgejo = {
    runtime = "nixos-container";
    profile = "nixos-container";
    tier = "critical";
    nixos.configuration = ./configuration.nix;
    ports = [ { port = 2222; } ];
    routes.code.port = 3000;
  };

  resource.incus_instance.forgejo = {
    depends_on = [ "incus_storage_volume.forgejo-persist" ];
    config."security.nesting" = "true";
    device = [
      {
        name = "ssh";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:2222";
          connect = "tcp:0.0.0.0:2222";
          nat = "true";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "forgejo-persist";
          path = "/persist";
        };
      }
    ];
  };

  resource.incus_storage_volume."forgejo-persist" = {
    name = "forgejo-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config = {
      "security.shifted" = "true";
    };
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
