{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.system.healthcheck.command = lib.mkOption {
    type = lib.types.nullOr lib.types.nonEmptyStr;
    default = null;
    description = ''
      Shell command installed as sw/bin/healthcheck for workload activation
      probes. Every NixOS workload must set it. The command must be single-shot
      and local-only. When null, no healthcheck is installed.
    '';
  };

  config = lib.mkIf (config.system.healthcheck.command != null) {
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "healthcheck" ''
        set -euo pipefail
        ${config.system.healthcheck.command}
      '')
    ];
  };
}
