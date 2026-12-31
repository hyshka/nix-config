{
  config,
  lib,
  pkgs,
  workloadMetadata,
  workloadRemote,
  ...
}:
import ../caddy/common.nix
  {
    secretFile = ./secrets/caddy.yaml;
    wildcard = false;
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
