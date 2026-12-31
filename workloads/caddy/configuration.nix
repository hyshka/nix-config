{
  config,
  lib,
  pkgs,
  workloadMetadata,
  workloadRemote,
  ...
}:
import ./common.nix
  {
    secretFile = ./secrets/caddy.yaml;
    wildcard = true;
  }
  {
    inherit
      config
      lib
      pkgs
      workloadMetadata
      workloadRemote
      ;
  }
