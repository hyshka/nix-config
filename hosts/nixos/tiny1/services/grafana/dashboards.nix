{ lib, pkgs, ... }:
let
  dashboards = lib.genAttrs [
    "host"
    "fleet"
  ] (name: builtins.fromJSON (builtins.readFile ./dashboards/${name}.json));

  dashboardDir = pkgs.runCommand "grafana-dashboards" { } ''
    mkdir -p $out
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        name: dashboard:
        "cp ${pkgs.writeText "grafana-${name}.json" (builtins.toJSON dashboard)} $out/${name}.json"
      ) dashboards
    )}
  '';
in
{
  services.grafana.provision.dashboards.settings = {
    apiVersion = 1;
    providers = [
      {
        name = "nix";
        type = "file";
        disableDeletion = false;
        allowUiUpdates = false;
        updateIntervalSeconds = 60;
        options.path = dashboardDir;
      }
    ];
  };
}
