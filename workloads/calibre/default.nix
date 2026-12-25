let
  platform = import ../../platform.nix;
in
{
  workloads.calibre = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes.library.port = 8083;
  };

  resource.incus_instance.calibre = {
    depends_on = [ "incus_storage_volume.calibre-persist" ];
    config."raw.idmap" = "gid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "calibre-persist";
          path = "/persist";
        };
      }
      {
        name = "books";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter/media/books";
          path = "/mnt/books";
        };
      }
    ];
  };

  resource.incus_storage_volume."calibre-persist" = {
    name = "calibre-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
