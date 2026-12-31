{ secretFile, wildcard }:
{
  config,
  lib,
  pkgs,
  workloadMetadata,
  workloadRemote,
  ...
}:
let
  platform = import ../../platform.nix;

  generatedRoutes = lib.concatLists (
    lib.mapAttrsToList (
      _name: workload:
      lib.optionals (workload.remote == workloadRemote) (
        lib.mapAttrsToList (label: route: {
          inherit label;
          inherit (route) host upstream;
        }) workload.routes
      )
    ) workloadMetadata
  );

  inlineRoutes = map (route: {
    inherit (route)
      label
      host
      upstream
      extra
      ;
  }) (builtins.filter (route: route.remote == workloadRemote) platform.inlineRoutes);

  allRoutes = generatedRoutes ++ inlineRoutes;

  indentExtra =
    extra: lib.concatMapStringsSep "\n" (line: "    ${line}") (lib.splitString "\n" extra);

  reverseProxy =
    route:
    "reverse_proxy ${route.upstream}${
      lib.optionalString ((route.extra or "") != "") " {\n${indentExtra route.extra}\n  }"
    }";

  wildcardRouteBlock = route: ''
    @${route.label} host ${route.host}
    handle @${route.label} {
      ${reverseProxy route}
    }
  '';

  wildcardRouteBlocks = lib.concatStringsSep "\n" (map wildcardRouteBlock allRoutes);

  explicitHost =
    route:
    lib.nameValuePair "https://${route.host}" {
      logFormat = "level INFO";
      extraConfig = ''
        tls {
          dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        }

        ${reverseProxy route}
      '';
    };

  virtualHosts =
    if wildcard then
      {
        "https://*.home.hyshka.com" = {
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

            ${wildcardRouteBlocks}
            handle {
              abort
            }
          '';
        };
      }
    else
      lib.listToAttrs (map explicitHost allRoutes);
in
{
  environment.persistence."/persist" = {
    directories = [
      "/var/lib/caddy"
    ];
  };

  sops.secrets.caddy-envFile = {
    sopsFile = secretFile;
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
    inherit virtualHosts;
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
