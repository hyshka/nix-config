let
  platform = import ../../platform.nix;
in
{
  workloadRoutes.calibre.library.port = 8083;

  nixosImages.calibre = {
    configuration = ./configuration.nix;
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
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
