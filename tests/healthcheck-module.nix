{
  lib,
  pkgs,
  module,
}:
let
  evalPackages =
    command:
    (lib.evalModules {
      modules = [
        module
        {
          options.environment.systemPackages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [ ];
          };
        }
        {
          _module.args.pkgs = pkgs;
          system.healthcheck.command = command;
        }
      ];
    }).config.environment.systemPackages;

  findHealthcheck =
    packages: lib.findFirst (package: (package.name or "") == "healthcheck") null packages;

  healthy = findHealthcheck (evalPackages "echo healthy");
  failing = findHealthcheck (evalPackages "exit 7");
  absent = findHealthcheck (evalPackages null);
in
if healthy == null then
  throw "healthcheck-module: command did not install a healthcheck package"
else if failing == null then
  throw "healthcheck-module: exit 7 command did not install a healthcheck package"
else if absent != null then
  throw "healthcheck-module: null command installed a healthcheck package"
else
  pkgs.runCommand "healthcheck-module-test" { } ''
    set -euo pipefail
    test -x ${healthy}/bin/healthcheck
    output=$(${healthy}/bin/healthcheck)
    test "$output" = healthy
    set +e
    ${failing}/bin/healthcheck
    status=$?
    set -e
    test "$status" -eq 7
    touch $out
  ''
