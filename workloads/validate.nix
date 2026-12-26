{ lib }:
let
  validation = import ./validation.nix { inherit lib; };
in
{
  inherit (validation) portType allViolations;
}
