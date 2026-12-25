let
  platform = import ../../platform.nix;
in
{
  workloads.media-download = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes = {
      qbittorrent.port = 8080;
      sabnzbd.port = 8085;
    };
  };

  resource.incus_instance.media-download = {
    depends_on = [ "incus_storage_volume.media-download-persist" ];
    config."raw.idmap" = "gid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "media-download-persist";
          path = "/persist";
        };
      }
      {
        name = "data";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter";
          path = "/data";
        };
      }
    ];
  };

  resource.incus_storage_volume."media-download-persist" = {
    name = "media-download-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
