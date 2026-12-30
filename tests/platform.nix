{ lib, pkgs }:
let
  platform = import ../platform.nix;

  expected = {
    cache = {
      url = "http://tiny1.tail7dfc7.ts.net:5751";
      bridgeUrl = "http://10.223.27.1:5751";
      publicKey = "nix-cache-1:7yLfCZE5Ne+JpeFrE0JbiqQsROI3wvutyhi2kB/927E=";
    };

    state = {
      bucket = "nix-config-tofu";
      key = "infra/terraform.tfstate";
      endpoint = "http://tiny1.tail7dfc7.ts.net:8333";
    };

    tiers = [
      "default"
      "critical"
    ];

    sopsKeyPath = "/persist/etc/sops/age.key";

    hosts = {
      tiny1 = {
        bridge = {
          name = "incusbr0";
          ipv4 = "10.223.27.1/24";
          gateway = "10.223.27.1";
          subnet = "10.223.27.0/24";
          prefix = "10.223.27.";
        };
        pools = {
          default = {
            driver = "dir";
            description = "SSD-backed storage for databases and container state";
            source = "/var/lib/incus/storage-pools/default";
          };
          storage = {
            driver = "dir";
            description = "HDD-based bulk data for backups, media, etc";
            source = "/mnt/storage/incus";
          };
        };
        projects = {
          default = {
            profiles = [ "nixos-container" ];
            pools = [
              "default"
              "storage"
            ];
          };
          lab-default = {
            profiles = [
              "nixos-container"
              "default"
            ];
            pools = [ "default" ];
          };
          lab-gpu = {
            profiles = [
              "default"
              "nixos-container"
            ];
            pools = [ "default" ];
          };
        };
      };

      starship = {
        bridge = {
          name = "incusbr0";
          ipv4 = "10.166.156.1/24";
          gateway = "10.166.156.1";
          subnet = "10.166.156.0/24";
          prefix = "10.166.156.";
        };
        pools = {
          default = {
            driver = "btrfs";
            description = "";
            source = "/var/lib/incus/disks/default.img";
            size = "100GiB";
          };
        };
        projects = {
          lab-ai = {
            profiles = [ "nixos-container" ];
            pools = [ "default" ];
          };
          lab-default = {
            profiles = [ "default" ];
            pools = [ "default" ];
          };
        };
      };
    };

    baseTargets = [
      {
        remote = "tiny1";
        project = "lab-default";
        kind = "container";
      }
      {
        remote = "tiny1";
        project = "lab-default";
        kind = "virtual-machine";
      }
      {
        remote = "tiny1";
        project = "lab-gpu";
        kind = "container";
      }
      {
        remote = "starship";
        project = "lab-default";
        kind = "container";
      }
      {
        remote = "starship";
        project = "lab-ai";
        kind = "container";
      }
    ];

    inlineRoutes = [
      {
        remote = "tiny1";
        label = "hass";
        host = "hass.home.hyshka.com";
        upstream = "http://haos.incus:8123";
        extra = "";
      }
      {
        remote = "tiny1";
        label = "grafana";
        host = "grafana.home.hyshka.com";
        upstream = "http://10.223.27.1:3002";
        extra = "";
      }
      {
        remote = "tiny1";
        label = "syncthing";
        host = "syncthing.home.hyshka.com";
        upstream = "http://syncthing.incus:8384";
        extra = "header_up Host {upstream_hostport}";
      }
      {
        remote = "tiny1";
        label = "incus";
        host = "incus.home.hyshka.com";
        upstream = "https://10.223.27.1:8443";
        extra = "# can't configure Incus public address, must pass correct forwarded headers for oidc callback to work\nheader_up Host incus.home.hyshka.com\ntransport http {\n  tls_insecure_skip_verify\n}";
      }
    ];

    ids = {
      mediaGid = 13000;
    };
  };

  keys = builtins.attrNames expected;

  fieldFailures = lib.concatMap (
    key:
    if !(platform ? ${key}) then
      [ "missing key ${key}" ]
    else
      lib.optional (platform.${key} != expected.${key})
        "${key}: expected ${builtins.toJSON expected.${key}}, got ${builtins.toJSON platform.${key}}"
  ) keys;

  unexpected = builtins.filter (key: !(expected ? ${key})) (builtins.attrNames platform);

  failures =
    fieldFailures ++ lib.optional (unexpected != [ ]) "unexpected keys: ${builtins.toJSON unexpected}";
in
if failures != [ ] then
  throw "platform: ${lib.concatStringsSep "; " failures}"
else
  pkgs.runCommand "platform-test" { } ''
    touch $out
  ''
