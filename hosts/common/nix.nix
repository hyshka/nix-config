{
  inputs,
  lib,
  config,
  pkgs,
  ...
}:
{
  nix = {
    registry = lib.mapAttrs (_: value: { flake = value; }) inputs;

    settings.nix-path = lib.mapAttrsToList (key: value: "${key}=${value.to.path}") config.nix.registry;

    package = pkgs.nixVersions.latest;

    channel.enable = false;

    daemonCPUSchedPolicy = "batch";
    daemonIOSchedClass = "idle";
    daemonIOSchedPriority = 7;

    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
        "ca-derivations"
      ];
      auto-optimise-store = true;
      warn-dirty = false;
      trusted-users = [ "@wheel" ];
      connect-timeout = 5;
      fallback = true;
      min-free = lib.mkDefault "512M";
      max-free = lib.mkDefault "3000M";
    };
  };

  systemd.services.nix-daemon.serviceConfig.OOMScoreAdjust = 250;
}
