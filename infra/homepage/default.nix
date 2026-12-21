{ inputs, lib, ... }:
let
  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  render = name: source: pkgs.writeText name (builtins.readFile source);
  configFiles = {
    "settings.yaml" = render "settings.yaml" ./settings.yaml;
    "bookmarks.yaml" = render "bookmarks.yaml" ./bookmarks.yaml;
    "services.yaml" = render "services.yaml" ./services.yaml;
    "widgets.yaml" = render "widgets.yaml" ./widgets.yaml;
    "docker.yaml" = render "docker.yaml" ./docker.yaml;
    "kubernetes.yaml" = render "kubernetes.yaml" ./kubernetes.yaml;
    "proxmox.yaml" = render "proxmox.yaml" ./proxmox.yaml;
    "custom.css" = pkgs.writeText "custom.css" "";
    "custom.js" = pkgs.writeText "custom.js" "";
  };
in
{
  workloadRoutes.homepage.dashboard.port = 8082;

  resource.incus_instance.homepage = {
    name = "homepage";
    project = "lab-default";
    remote = "tiny1";
    type = "container";
    image = "oci-github:gethomepage/homepage:v2.10.0@sha256:4bc3722255a9265326a963ec0897fd4281a3431f7506e0b4f72dd51187f2242f";
    config = {
      "environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
      "environment.PORT" = "8082";
      "environment.HOMEPAGE_ALLOWED_HOSTS" = "dashboard.home.hyshka.com";
      "environment.LOG_TARGETS" = "stdout";
      "oci.entrypoint" =
        "/tools/sops exec-env /persist/etc/sops/homepage.yaml " + ''"docker-entrypoint.sh node server.js"'';
      "boot.autorestart" = "true";
    };
    depends_on = [
      "incus_storage_volume.homepage-config"
      "incus_storage_volume.homepage-persist"
      "incus_storage_volume.oci-tools-sops"
    ];
    device = [
      {
        name = "config";
        type = "disk";
        properties = {
          pool = "default";
          source = "homepage-config";
          path = "/app/config";
        };
      }
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "homepage-persist";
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

  resource.incus_storage_volume."homepage-config" = {
    name = "homepage-config";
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

  resource.incus_storage_volume."homepage-persist" = {
    name = "homepage-persist";
    pool = "default";
    project = "lab-default";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
