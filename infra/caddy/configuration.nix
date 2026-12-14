{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Host bridge IP for proxying services on the host
  host_ip = "10.223.27.1";

  routes = {
    bindery = "http://media-arr.incus:8787";
    code = "http://forgejo.incus:3000";
    dashboard = "http://homepage.incus:8082";
    hass = "http://haos.incus:8123";
    immich = "http://immich.incus:2283";
    immich-kiosk = "http://immich-kiosk.incus:3000";
    jellyfin = "http://jellyfin.incus:8096";
    jellyseerr = "http://media-arr.incus:5055";
    library = "http://calibre.incus:8083";
    ntfy = "http://ntfy.incus:2586";
    paperless = "http://paperless.incus:28981";
    pinchflat = "http://pinchflat.incus:8945";
    prowlarr = "http://media-arr.incus:9696";
    qbittorrent = "http://media-download.incus:8080";
    radarr = "http://media-arr.incus:7878";
    sabnzbd = "http://media-download.incus:8085";
    silverbullet = "http://silverbullet.incus:3000";
    sonarr = "http://media-arr.incus:8989";
  };

  routeBlocks = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: upstream: ''
      @${name} host ${name}.home.hyshka.com
      handle @${name} {
        reverse_proxy ${upstream}
      }
    '') routes
  );
in
{
  # Persist only Caddy's ACME state; logs stay on the root disk.
  environment.persistence."/persist" = {
    directories = [
      "/var/lib/caddy"
    ];
  };

  sops.age.keyFile = lib.mkForce "/persist/etc/sops/age.key";

  sops.secrets.caddy-envFile = {
    sopsFile = ./secrets/caddy.yaml;
    owner = config.services.caddy.user;
    group = config.services.caddy.group;
  };

  services.caddy = {
    enable = true;
    openFirewall = true;
    package = pkgs.caddy-cloudflare;
    email = "bryan@hyshka.com";
    logFormat = ''
      level INFO
    '';
    globalConfig = ''
      servers {
        metrics {
          per_host
        }
      }
    '';
    # Cloudflare DNS config for hyshka.com
    # A *.home => tiny1 tailscale IP
    # must be A record instead of CNAME because of https://github.com/tailscale/tailscale/issues/7650
    virtualHosts."https://*.home.hyshka.com" = {
      logFormat = ''
        output file ${config.services.caddy.logDir}/access-*.home.hyshka.com.log {
          # Allow caddy group to read logs, used by Promtail
          mode 640
        }
      '';
      extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }

        ${routeBlocks}
        @grafana host grafana.home.hyshka.com
        handle @grafana {
          reverse_proxy http://${host_ip}:3002
        }

        @syncthing host syncthing.home.hyshka.com
        handle @syncthing {
          reverse_proxy http://syncthing.incus:8384 {
            header_up Host {upstream_hostport}
          }
        }

        @incus host incus.home.hyshka.com
        handle @incus {
          reverse_proxy https://${host_ip}:8443 {
            # can't configure Incus public address, must pass correct forwarded headers for oidc callback to work
            header_up Host incus.home.hyshka.com
            transport http {
              tls_insecure_skip_verify
            }
          }
        }

        handle {
          abort
        }
      '';
    };
  };

  systemd.services.caddy = {
    serviceConfig = {
      EnvironmentFile = config.sops.secrets.caddy-envFile.path;
    };
  };
}
