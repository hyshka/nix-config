{ modulesPath, pkgs, ... }:
{
  imports = [ "${modulesPath}/profiles/minimal.nix" ];

  time.timeZone = "UTC";
  fonts.fontconfig.enable = false;
  xdg.menus.enable = false;

  environment.systemPackages = with pkgs; [
    neovim
    yazi
    htop
    git
    dix
    ncdu
    parted
    smartmontools
    dig
    curl
    knot-dns
    openssl
    usbutils
    pciutils
    rsync
  ];
}
