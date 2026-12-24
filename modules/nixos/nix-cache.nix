{
  config,
  lib,
  ...
}:
let
  platform = import ../../platform.nix;
in
{
  options.services.nix-cache = {
    enable = lib.mkEnableOption "the signed workload closure cache";
  };

  config = lib.mkIf config.services.nix-cache.enable {
    nix.settings = {
      extra-substituters = [ platform.cache.url ];
      extra-trusted-public-keys = [ platform.cache.publicKey ];
      require-sigs = true;
    };
  };
}
