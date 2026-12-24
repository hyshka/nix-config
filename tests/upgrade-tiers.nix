{ lib, pkgs }:
let
  tiers = import ../workloads/upgrade-tiers.nix {
    workloads = {
      alpha = {
        tier = null;
      };
      caddy = {
        tier = "critical";
      };
      forgejo = {
        tier = "critical";
      };
      paused = {
        tier = "hold";
      };
      paused-critical = {
        tier = [
          "critical"
          "hold"
        ];
      };
      zeta = { };
    };
  };

  expected = {
    default = [
      "alpha"
      "zeta"
    ];
    critical = [
      "caddy"
      "forgejo"
    ];
  };
in
lib.throwIfNot (tiers == expected)
  "upgrade-tiers: expected ${builtins.toJSON expected}, got ${builtins.toJSON tiers}"
  (
    pkgs.runCommand "upgrade-tiers-test" { } ''
      touch $out
    ''
  )
