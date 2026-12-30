{
  lib,
  inputs,
  ...
}:
{
  imports = [
    "${inputs.nixpkgs}/nixos/modules/virtualisation/lxc-container.nix"
    "${inputs.nixpkgs}/nixos/modules/profiles/image-based-appliance.nix"
    "${inputs.nixpkgs}/nixos/modules/profiles/perlless.nix"
    inputs.sops-nix.nixosModules.sops
    inputs.impermanence.nixosModules.impermanence
    ../modules/nixos/nix-cache.nix
    ../modules/nixos/healthcheck.nix
    ../modules/nixos/workload-sops.nix
    ../modules/nixos/workload-logs.nix
    ../modules/nixos/workload-persistence.nix
  ];

  services.nix-cache.enable = true;

  # Base configuration
  system.stateVersion = "23.11";

  nix.enable = lib.mkForce true;
  system.switch.enable = lib.mkForce true;
  system.disableInstallerTools = true;
  system.tools.nixos-rebuild.enable = false;
  system.installer.channel.enable = false;

  # incus config device add paperless persist disk source=paperless-persist path=/persist shift=true
  # Device only exists at runtime, fake it for now to build the rootfs
  fileSystems."/persist" = {
    mountPoint = "/persist";
    device = "none";
    fsType = "none";
    options = [ "bind" ];
    neededForBoot = lib.mkForce true;
  };

  services.userborn.importLegacyState = lib.mkDefault false;

  # image-based-appliance.nix enforces networkd, only use resolved
  networking.useHostResolvConf = false;

  # override from lxc-container
  documentation.enable = lib.mkOverride 900 false;
  documentation.nixos.enable = lib.mkOverride 900 false;
  programs.command-not-found.enable = lib.mkOverride 900 false;

  # reduce container size
  programs.bash.completion.enable = false;
  fonts.fontconfig.enable = false;
  appstream.enable = false;
  services.openssh.enable = false;

  # overlayfs mount requires CAP_SYS_ADMIN
  # can't go fully perlless until NixOS supports systemd-tmpfiles /etc management
  system.etc.overlay.enable = false;
  system.forbiddenDependenciesRegexes = lib.mkForce [ ];
}
