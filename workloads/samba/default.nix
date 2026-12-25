{
  workloads.samba = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    ports = [
      { port = 139; }
      { port = 445; }
      {
        port = 5353;
        protocol = "udp";
      }
    ];
  };

  resource.incus_instance.samba = {
    depends_on = [
      "incus_storage_volume.samba-persist"
      "incus_storage_volume.samba-tm_share"
    ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "samba-persist";
          path = "/persist";
        };
      }
      {
        name = "tcp";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:139,445";
          connect = "tcp:127.0.0.1:139,445";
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
        name = "tm_share";
        type = "disk";
        properties = {
          pool = "default";
          source = "samba-tm_share";
          path = "/srv/tm_share";
        };
      }
    ];
  };

  resource.incus_storage_volume."samba-persist" = {
    name = "samba-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."samba-tm_share" = {
    name = "samba-tm_share";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
