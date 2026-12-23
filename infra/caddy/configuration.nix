{
  config,
  lib,
  pkgs,
  workloadMetadata,
  workloadRemote,
  ...
}:
let
  # Host bridge IP for proxying services on the host
  host_ip = "10.223.27.1";

  routeBlocks = lib.concatStringsSep "\n" (
    lib.concatLists (
      lib.mapAttrsToList (
        _name: workload:
        lib.optionals (workload.remote == workloadRemote) (
          lib.mapAttrsToList (label: route: ''
            @${label} host ${route.host}
            handle @${label} {
              reverse_proxy ${route.upstream}
            }
          '') workload.routes
        )
      ) workloadMetadata
    )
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
        @hass host hass.home.hyshka.com
        handle @hass {
          reverse_proxy http://haos.incus:8123
        }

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

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet caddy || fail "caddy is not active"
    response="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 http://127.0.0.1:2019/metrics)" || fail "caddy metrics request failed"
    ${pkgs.gnugrep}/bin/grep -qxF 'caddy_config_last_reload_successful 1' <<< "$response" || fail "caddy config reload did not succeed"
  '';
}
