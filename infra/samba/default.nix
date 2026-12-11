{
  nixosImages.samba = {
    configuration = ./configuration.nix;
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
    depends_on = [ "incus_storage_volume.samba-persist" ];
    config."raw.idmap" = "uid 1000 1000\ngid 100 100";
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
        name = "mediacenter";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter";
          path = "/mnt/storage/mediacenter";
        };
      }
      {
        name = "tm_share";
        type = "disk";
        properties = {
          source = "/mnt/storage/tm_share";
          path = "/mnt/storage/tm_share";
        };
      }
    ];
  };

  resource.incus_storage_volume."samba-persist" = {
    name = "samba-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
