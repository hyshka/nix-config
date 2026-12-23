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

  users.mutableUsers = false;
  services.userborn.importLegacyState = lib.mkDefault false;

  # The data disk is attached by Incus at /persist (see each image's
  # resource.incus_instance in infra/<name>/default.nix). Mount it in the
  # initrd, otherwise the sops activation phase runs before Incus' agent mounts
  # the share and cannot read the age identity. The agent skips a mount point
  # that already exists.
  fileSystems."/persist" = {
    device = "incus_persist";
    fsType = "virtiofs";
    neededForBoot = true;
  };

  sops.age.keyFile = "/persist/etc/sops/age.key";

  environment.persistence."/persist".enableWarnings = lib.mkDefault false;
}
