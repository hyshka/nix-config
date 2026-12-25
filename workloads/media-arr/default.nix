let
  platform = import ../../platform.nix;
in
{
  workloads.media-arr = {
    runtime = "nixos-container";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes = {
      jellyseerr.port = 5055;
      prowlarr.port = 9696;
      radarr.port = 7878;
      sonarr.port = 8989;
    };
  };

  resource.incus_instance.media-arr = {
    depends_on = [ "incus_storage_volume.media-arr-persist" ];
    config."raw.idmap" =
      "uid 274 274\nuid 275 275\nuid 997 997\nuid 998 998\nuid 61654 61654\ngid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
    config."security.nesting" = "true";
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "media-arr-persist";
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

  resource.incus_storage_volume."media-arr-persist" = {
    name = "media-arr-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
