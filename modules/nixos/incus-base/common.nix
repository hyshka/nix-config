{
  lib,
  modulesPath,
  pkgs,
  ...
}:
{
  imports = [
    "${modulesPath}/profiles/minimal.nix"
    ../nix-cache.nix
  ];

  system.stateVersion = "26.05";

  services.nix-cache.enable = true;

  documentation.enable = lib.mkForce false;
  documentation.nixos.enable = lib.mkForce false;
  programs.command-not-found.enable = false;

  environment.systemPackages = [ pkgs.bashInteractive ];

  nix.enable = true;
  system.installer.channel.enable = false;

  services.openssh.enable = lib.mkForce false;
}
