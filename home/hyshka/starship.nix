{
  config,
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    ./global.nix
    ../desktop/alacritty.nix
    ../desktop/plasma.nix
    ../desktop/zwift.nix
    ../ai/opencode.nix
    ../nixvim
    ../cli
    ../desktop/font.nix
    ../desktop/espanso.nix
  ];

  targets.genericLinux.nixGL.packages = inputs.nixGL.packages;

  home.file.".config/StardewValley/Saves".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/Games/Roms/ports/stardewvalley/savedata/Saves";

  home.packages = with pkgs; [
    discord
    vesktop
    slack
    darktable
    hugin
    inkscape-with-extensions
    mpv
    #handbrake
    delfin
    jellyflix
    obs-studio
    libreoffice-qt
    zathura
    spotify
    #etlegacy # can't install 32 bit version on 64 bit OS for TC:E
    #yuzu-mainline
    lutris
    yubikey-manager
    corectrl
    incus
    brave
    solaar
    chrysalis # keyboard firmware
  ];
}
