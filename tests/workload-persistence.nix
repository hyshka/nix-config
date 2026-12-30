{ lib, pkgs }:
let
  evaluate =
    directories:
    (lib.evalModules {
      modules = [
        ../modules/nixos/workload-persistence.nix
        {
          options = {
            environment.persistence."/persist".directories = lib.mkOption {
              type = lib.types.listOf (
                lib.types.submodule {
                  options.directory = lib.mkOption { type = lib.types.str; };
                }
              );
              default = [ ];
            };
            systemd.tmpfiles.rules = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
          };
          config.environment.persistence."/persist".directories = map (directory: {
            inherit directory;
          }) directories;
        }
      ];
    }).config.systemd.tmpfiles.rules;

  rulesFor = evaluate;
  expected = [
    "d /persist/var/lib/private 0700 root root -"
    "d /var/lib/private 0700 root root -"
  ];
  nested = rulesFor [ "/var/lib/private/forgejo-runner" ];
  root = rulesFor [ "/var/lib/private" ];
  publicPath = rulesFor [ "/var/lib/forgejo" ];
  lookalike = rulesFor [ "/var/lib/privateer" ];

  checks = [
    {
      ok = nested == expected;
      message = "private child did not enforce private root mode: ${builtins.toJSON nested}";
    }
    {
      ok = root == expected;
      message = "private root did not enforce its own mode: ${builtins.toJSON root}";
    }
    {
      ok = publicPath == [ ];
      message = "public path added private root rules: ${builtins.toJSON publicPath}";
    }
    {
      ok = lookalike == [ ];
      message = "lookalike path added private root rules: ${builtins.toJSON lookalike}";
    }
  ];

  failures = map (check: check.message) (builtins.filter (check: !check.ok) checks);
in
if failures != [ ] then
  throw ("workload-persistence: " + lib.concatStringsSep "; " failures)
else
  pkgs.runCommand "workload-persistence-test" { } ''
    touch $out
  ''
