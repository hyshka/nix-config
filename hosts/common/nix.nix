{
  inputs,
  lib,
  config,
  pkgs,
  ...
}:
{
  services.nix-cache.enable = true;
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
      extra-substituters = [
        "https://nix-community.cachix.org"
        "https://mic92.cachix.org"
        "https://catppuccin.cachix.org"
        "https://cache.numtide.com"
      ];
      extra-trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "mic92.cachix.org-1:gi8IhgiT3CYZnJsaW7fxznzTkMUOn1RY4GmXdT/nXYQ="
        "catppuccin.cachix.org-1:noG/4HkbhJb+lUAdKrph6LaozJvAeEEZj4N732IysmU="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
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
