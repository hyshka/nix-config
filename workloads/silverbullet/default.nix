{
  workloads.silverbullet = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    routes.silverbullet.port = 3000;
    oci.image = "oci-github:silverbulletmd/silverbullet:3.0.1@sha256:c6604f0daef79a842bbee366abb843f88723c4b0504549078da56778a9d854b4";
  };

  resource.incus_instance.silverbullet = {
    config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
    config."oci.entrypoint" =
      "/tools/sops exec-env /persist/etc/sops/silverbullet.yaml "
      + ''"/sbin/tini -- /docker-entrypoint.sh"'';
    config."boot.autorestart" = "true";
    depends_on = [
      "incus_storage_volume.silverbullet_data"
      "incus_storage_volume.silverbullet-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "data";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet_data";
          path = "/data";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "silverbullet-persist";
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
    ];
  };

  resource.incus_storage_volume."silverbullet_data" = {
    name = "silverbullet_data";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };

  resource.incus_storage_volume."silverbullet-persist" = {
    name = "silverbullet-persist";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
