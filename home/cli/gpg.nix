{
  pkgs,
  ...
}:
let
  isLinux = pkgs.stdenv.hostPlatform.isLinux;
  pinentry =
    if !isLinux then
      {
        package = pkgs.pinentry_mac;
      }
    else
      {
        package = pkgs.pinentry-curses;
      };
in
{
  services.gpg-agent = {
    enable = true;
    pinentry.package = pinentry.package;
    defaultCacheTtl = 1800; # 30 min
    defaultCacheTtlSsh = 1800; # 30 min
  };

  programs.gpg.enable = true;
}
