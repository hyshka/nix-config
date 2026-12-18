{
  resource.incus_instance.silverbullet = {
    name = "silverbullet";
    project = "lab-default";
    remote = "tiny1";
    image = "oci-github:silverbulletmd/silverbullet:2.11.0@sha256:535efe0a5d97587593edd88dfd7b2523f7c3a11482aa5c75887cce64f741acfc";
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
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };

  resource.incus_storage_volume."silverbullet-persist" = {
    name = "silverbullet-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
