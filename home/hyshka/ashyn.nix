{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    ./global.nix
    ../desktop/alacritty.nix
    ../desktop/sway.nix
    ../nixvim
    ../cli
    ../desktop/font.nix
  ];

  targets.genericLinux.nixGL.packages = inputs.nixGL.packages;

  home.packages = with pkgs; [
    libreoffice-qt
    brave
    incus
  ];
}
