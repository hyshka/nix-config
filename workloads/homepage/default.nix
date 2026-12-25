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
  workloads.homepage = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    routes.dashboard.port = 8082;
    oci = {
      image = "oci-github:gethomepage/homepage:v2.11.0@sha256:4a82cc6e2cd63d709039a9ea8827274751a1bb04575ef354b8f7295c1d5403b3";
      type = "container";
    };
  };

  resource.incus_instance.homepage = {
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
    remote = "tiny1";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
    lifecycle.ignore_changes = [ "remote" ];
  };
}
