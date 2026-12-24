{
  lib,
  inputs,
  ...
}:
{
  imports = [
    "${inputs.nixpkgs}/nixos/modules/virtualisation/incus-virtual-machine.nix"
    "${inputs.nixpkgs}/nixos/modules/profiles/perlless.nix"
    inputs.sops-nix.nixosModules.sops
    inputs.impermanence.nixosModules.impermanence
    ../modules/nixos/nix-cache.nix
    ../modules/nixos/healthcheck.nix
  ];

  services.nix-cache.enable = true;

  # Base configuration
  system.stateVersion = "23.11";

  nix.enable = true;
  system.switch.enable = true;
  system.disableInstallerTools = true;
  system.tools.nixos-rebuild.enable = false;
  system.installer.channel.enable = false;
  services.openssh.enable = lib.mkForce false;

  users.mutableUsers = false;
  services.userborn.importLegacyState = lib.mkDefault false;

  fileSystems."/persist" = {
    device = "incus_persist";
    fsType = "virtiofs";
    neededForBoot = true;
  };

  sops.age.keyFile = "/persist/etc/sops/age.key";

  environment.persistence."/persist".enableWarnings = lib.mkDefault false;
}
