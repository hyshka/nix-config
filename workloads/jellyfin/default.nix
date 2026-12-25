let
  platform = import ../../platform.nix;
in
{
  workloads.jellyfin = {
    runtime = "nixos-container";
    project = "lab-gpu";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes.jellyfin.port = 8096;
  };

  resource.incus_instance.jellyfin = {
    depends_on = [ "incus_storage_volume.jellyfin-persist" ];
    config."raw.idmap" = "gid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "jellyfin-persist";
          path = "/persist";
        };
      }
      {
        name = "media";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter/media";
          path = "/data";
        };
      }
      {
        name = "gpu";
        type = "gpu";
        properties = {
          gid = "303";
        };
      }
    ];
  };

  resource.incus_storage_volume."jellyfin-persist" = {
    name = "jellyfin-persist";
    pool = "default";
    project = "lab-gpu";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
