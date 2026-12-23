{ inputs, lib, ... }:
let
  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  render = name: source: pkgs.writeText name (builtins.readFile source);
  configFiles = {
    "server.yml" = render "server.yml" ./server.yml;
  };
in
{
  workloadRoutes.ntfy.ntfy.port = 2586;

  workloadPorts.ntfy = [
    {
      port = 2586;
      interfaces = [ "lo" ];
    }
  ];

  resource.incus_instance.ntfy = {
    name = "ntfy";
    project = "lab-default";
    remote = "tiny1";
    type = "container";
    image = "oci-docker:binwiederhier/ntfy:v2.39.0@sha256:0d9454429e6ae94723076da75068319e9ad6a9a0d1a4cf73004ba9f21a48e16d";
    config = {
      "environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
      "oci.entrypoint" = "/tools/sops exec-env /persist/etc/sops/ntfy.yaml \"ntfy serve\"";
      "boot.autorestart" = "true";
    };
    depends_on = [
      "incus_storage_volume.ntfy-cache"
      "incus_storage_volume.ntfy-config"
      "incus_storage_volume.ntfy-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "http";
        type = "proxy";
        properties = {
          listen = "tcp:0.0.0.0:2586";
          connect = "tcp:127.0.0.1:2586";
        };
      }
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "ntfy-config";
          path = "/etc/ntfy";
        };
      }
      {
        name = "cache";
        type = "disk";
        properties = {
          pool = "default";
          source = "ntfy-cache";
          path = "/var/cache/ntfy";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "ntfy-persist";
          path = "/persist";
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

  resource.incus_storage_volume."ntfy-cache" = {
    name = "ntfy-cache";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };

  resource.incus_storage_volume."ntfy-config" = {
    name = "ntfy-config";
    pool = "default";
    project = "lab-default";
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    file = lib.mapAttrsToList (name: path: {
      source_path = "${path}";
      target_path = "/${name}";
      mode = "0644";
    }) configFiles;
  };

  resource.incus_storage_volume."ntfy-persist" = {
    name = "ntfy-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
