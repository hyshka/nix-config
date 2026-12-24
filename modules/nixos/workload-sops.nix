{ lib, ... }:
let
  platform = import ../../platform.nix;
in
{
  sops.age.keyFile = lib.mkForce platform.sopsKeyPath;
  environment.persistence."/persist".enableWarnings = lib.mkDefault false;
}
