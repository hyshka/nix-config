# This file (and the global directory) holds config that i use on all hosts
{
  outputs,
  ...
}:
{
  imports = [
    # Shared cross-platform modules
    ../../../common/nix.nix
    ../../../common/nixpkgs.nix
    ../../../common/zsh.nix
    ../../../common/sops.nix

    # NixOS-specific modules
    ./locale.nix
    ./openssh.nix
    ./tailscale.nix
  ]
  ++ (builtins.attrValues (
    builtins.removeAttrs outputs.nixosModules [
      "workload-logs"
      "workload-persistence"
      "workload-sops"
    ]
  ));

  hardware.enableRedistributableFirmware = true;

  security.sudo.execWheelOnly = true;
  services.resolved.settings.Resolve.LLMNR = "false";
  services.userborn.enable = true;

  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "03:15";
      extraArgs = "--keep-since 14d --keep 5";
    };
  };
}
