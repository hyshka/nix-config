{ lib, pkgs }:
let
  tiers = import ../workloads/upgrade-tiers.nix {
    workloads = {
      alpha = {
        critical = false;
        hold = false;
      };
      caddy = {
        critical = true;
      };
      forgejo = {
        critical = true;
        hold = false;
      };
      paused = {
        hold = true;
      };
      paused-critical = {
        critical = true;
        hold = true;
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
