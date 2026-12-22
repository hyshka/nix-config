{
  config,
  lib,
  ...
}:
{
  options.services.nix-cache = {
    enable = lib.mkEnableOption "the signed workload closure cache";
  };

  config = lib.mkIf config.services.nix-cache.enable {
    nix.settings = {
      extra-substituters = [ "http://tiny1.tail7dfc7.ts.net:5751" ];
      extra-trusted-public-keys = [
        "nix-cache-1:7yLfCZE5Ne+JpeFrE0JbiqQsROI3wvutyhi2kB/927E="
      ];
      require-sigs = true;
    };
  };
}
