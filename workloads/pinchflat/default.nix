let
  platform = import ../../platform.nix;
in
{
  workloads.pinchflat = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    routes.pinchflat.port = 8945;
    oci = {
      image = "oci-github:thebadfella/pinchflat-ngx:2026.12.1@sha256:173086af1891a95eedc2b3422f3111c633b84a4086b3cdc2795a9be05631afc1";
      type = "container";
    };
  };

  resource.incus_instance.pinchflat = {
    depends_on = [
      "incus_storage_volume.pinchflat-config"
      "incus_storage_volume.pinchflat-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    config = {
      "raw.idmap" = "gid ${toString platform.ids.mediaGid} ${toString platform.ids.mediaGid}";
      "oci.uid" = "998";
      "oci.gid" = toString platform.ids.mediaGid;
      "oci.entrypoint" = "/tools/sops exec-env /persist/etc/sops/pinchflat.yaml /app/bin/docker_start";
      "environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
      "environment.ENABLE_PROMETHEUS" = "true";
      "environment.MEDIA_PATH" = "/downloads";
      "environment.CONFIG_PATH" = "/config";
      "environment.DATABASE_PATH" = "/config/db/pinchflat.db";
      "environment.LOG_PATH" = "/config/logs/pinchflat.log";
      "environment.METADATA_PATH" = "/config/metadata";
      "environment.EXTRAS_PATH" = "/config/extras";
      "environment.TMPFILE_PATH" = "/config/tmp";
      "environment.TZ_DATA_PATH" = "/config/extras/elixir_tz_data";
      "environment.LOG_LEVEL" = "info";
      "environment.PORT" = "8945";
      "environment.TZ" = "America/Edmonton";
      "environment.UMASK" = "0002";
      "boot.autorestart" = "true";
    };
    device = [
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "pinchflat-config";
          path = "/config";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "pinchflat-persist";
          path = "/persist";
          readonly = "true";
        };
      }
      {
        name = "tools";
        type = "disk";
        properties = {
          pool = "default";
          source = "oci-tools-sops";
          path = "/tools";
          readonly = "true";
        };
      }
      {
        name = "downloads";
        type = "disk";
        properties = {
          source = "/mnt/storage/mediacenter/media/youtube";
          path = "/downloads";
        };
      }
    ];
  };

  resource.incus_storage_volume."pinchflat-config" = {
    name = "pinchflat-config";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    config."initial.uid" = "998";
    config."initial.gid" = toString platform.ids.mediaGid;
    config."initial.mode" = "0750";
    lifecycle.prevent_destroy = true;
  };

  resource.incus_storage_volume."pinchflat-persist" = {
    name = "pinchflat-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
