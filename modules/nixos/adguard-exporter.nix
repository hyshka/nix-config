{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.adguard-exporter;

  bindAddress =
    if lib.hasInfix ":" cfg.listenAddress then "[${cfg.listenAddress}]" else cfg.listenAddress;
in
{
  options.services.adguard-exporter = {
    enable = lib.mkEnableOption "Prometheus exporter for AdGuard Home";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.adguard-exporter;
      defaultText = lib.literalExpression "pkgs.adguard-exporter";
      description = "The adguard-exporter package to use.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "http://127.0.0.1:3000";
      description = "URL of the AdGuard Home web interface, including scheme and port.";
    };

    username = lib.mkOption {
      type = lib.types.str;
      default = "admin";
      description = "Username for the AdGuard Home API.";
    };

    passwordFile = lib.mkOption {
      type = lib.types.str;
      description = "File containing the AdGuard Home password, read once at startup.";
    };

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = "Address the exporter's HTTP server binds to.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 9618;
      description = "Port the exporter's HTTP server listens on.";
    };

    interval = lib.mkOption {
      type = lib.types.strMatching "[0-9]+(ms|s|m|h)([0-9]+(ms|s|m|h))*";
      default = "60s";
      description = "How often the exporter polls AdGuard Home, as a Go duration (for example 60s or 5m).";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open the exporter port in the firewall.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.adguard-exporter = {
      isSystemUser = true;
      group = "adguard-exporter";
      description = "AdGuard Home Prometheus exporter";
    };
    users.groups.adguard-exporter = { };

    systemd.services.adguard-exporter = {
      description = "Prometheus exporter for AdGuard Home";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];

      environment = {
        ADGUARD_SERVERS = cfg.address;
        ADGUARD_USERNAMES = cfg.username;
        ADGUARD_PASSWORDS_FILE = cfg.passwordFile;
        BIND_ADDR = "${bindAddress}:${toString cfg.port}";
        INTERVAL = cfg.interval;
      };

      serviceConfig = {
        ExecStart = "${lib.getExe cfg.package}";
        User = "adguard-exporter";
        Group = "adguard-exporter";
        Restart = "on-failure";
        RestartSec = 5;
        UMask = "0077";
        CapabilityBoundingSet = [ "" ];
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
      };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [ cfg.port ];
  };
}
