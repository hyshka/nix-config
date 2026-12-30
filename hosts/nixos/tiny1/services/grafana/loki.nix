{
  lib,
  pkgs,
  ...
}:
let
  lokiPort = 3031;
  pushPort = 3030;
  caddyfile = pkgs.writeText "loki-push-Caddyfile" ''
    {
      admin off
      auto_https off
    }

    http://:${toString pushPort} {
      @push {
        method POST
        path /loki/api/v1/push
      }

      handle @push {
        reverse_proxy 127.0.0.1:${toString lokiPort}
      }

      handle {
        respond "push only" 403
      }
    }
  '';
in
{
  # https://github.com/esselius/cfg/blob/7c9f50df327b9c2b43b863efdbef5f08860eb6de/nixos-modules/profiles/monitoring.nix#L178
  services.loki = {
    enable = true;
    configuration = {
      analytics.reporting_enabled = false;
      server = {
        http_listen_address = "127.0.0.1";
        http_listen_port = lokiPort;
        log_level = "warn";
      };
      auth_enabled = false;

      ingester = {
        lifecycler = {
          address = "127.0.0.1";
          ring = {
            kvstore.store = "inmemory";
            replication_factor = 1;
          };
          final_sleep = "0s";
        };
        chunk_idle_period = "5m";
        chunk_retain_period = "30s";
      };

      schema_config.configs = [
        {
          from = "2024-04-01";
          store = "tsdb";
          object_store = "filesystem";
          schema = "v13";
          index = {
            prefix = "index_";
            period = "24h";
          };
        }
      ];

      storage_config = {
        tsdb_shipper = {
          active_index_directory = "/var/lib/loki/tsdb-index";
          cache_location = "/var/lib/loki/tsdb-cache";
          cache_ttl = "24h";
        };
        filesystem.directory = "/var/lib/loki/chunks";
      };

      compactor = {
        working_directory = "/var/lib/loki";
        compactor_ring = {
          kvstore = {
            store = "inmemory";
          };
        };
      };
    };
  };

  systemd.services.loki-push = {
    description = "Push-only reverse proxy for Loki";
    wantedBy = [ "multi-user.target" ];
    wants = [ "loki.service" ];
    after = [
      "loki.service"
      "network.target"
    ];
    serviceConfig = {
      DynamicUser = true;
      StateDirectory = "loki-push";
      Environment = "HOME=/var/lib/loki-push";
      ExecStart = "${lib.getExe pkgs.caddy} run --config ${caddyfile} --adapter caddyfile";
      Restart = "always";
      RestartSec = 2;
    };
  };

  networking.firewall.interfaces = {
    tailscale0.allowedTCPPorts = [ pushPort ];
    incusbr0.allowedTCPPorts = [ pushPort ];
  };
}
