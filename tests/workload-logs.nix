{ lib, pkgs }:
let
  evaluate =
    args:
    lib.evalModules {
      modules = [
        ../modules/nixos/workload-logs.nix
        {
          options = {
            networking.hostName = lib.mkOption {
              type = lib.types.str;
              default = "caddy";
            };
            services.alloy.enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            environment.etc = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options.text = lib.mkOption { type = lib.types.str; };
                }
              );
              default = { };
            };
          };
        }
      ];
      specialArgs = args;
    };

  tiny1 = evaluate {
    workloadRemote = "tiny1";
    workloadProject = "lab-gpu";
  };
  starship = evaluate {
    workloadRemote = "starship";
    workloadProject = "lab-ai";
  };
  disabled = evaluate { };
  textOf = evaluated: evaluated.config.environment.etc."alloy/config.alloy".text;

  checks = [
    {
      ok = tiny1.config.services.alloy.enable;
      message = "tiny1 workload did not enable Alloy";
    }
    {
      ok = lib.hasInfix "http://10.223.27.1:3030/loki/api/v1/push" (textOf tiny1);
      message = "tiny1 workload has the wrong Loki URL";
    }
    {
      ok = lib.hasInfix ''host     = "tiny1"'' (textOf tiny1);
      message = "tiny1 workload has the wrong host label";
    }
    {
      ok = lib.hasInfix ''project  = "lab-gpu"'' (textOf tiny1);
      message = "tiny1 workload has the wrong project label";
    }
    {
      ok = lib.hasInfix ''instance = "caddy"'' (textOf tiny1);
      message = "tiny1 workload has the wrong instance label";
    }
    {
      ok = starship.config.services.alloy.enable;
      message = "starship workload did not enable Alloy";
    }
    {
      ok = lib.hasInfix "http://tiny1.tail7dfc7.ts.net:3030/loki/api/v1/push" (textOf starship);
      message = "starship workload has the wrong Loki URL";
    }
    {
      ok = lib.hasInfix ''host     = "starship"'' (textOf starship);
      message = "starship workload has the wrong host label";
    }
    {
      ok = lib.hasInfix ''project  = "lab-ai"'' (textOf starship);
      message = "starship workload has the wrong project label";
    }
    {
      ok = lib.hasInfix ''instance = "caddy"'' (textOf starship);
      message = "starship workload has the wrong instance label";
    }
    {
      ok = !disabled.config.services.alloy.enable;
      message = "unconfigured workload enabled Alloy";
    }
    {
      ok = !(disabled.config.environment.etc ? "alloy/config.alloy");
      message = "unconfigured workload rendered an Alloy config";
    }
  ];

  failures = map (check: check.message) (builtins.filter (check: !check.ok) checks);
in
if failures != [ ] then
  throw ("workload-logs: " + lib.concatStringsSep "; " failures)
else
  pkgs.runCommand "workload-logs-test" { } ''
    touch $out
  ''
