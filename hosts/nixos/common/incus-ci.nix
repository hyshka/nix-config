{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Private key is the sops secret `incus-ci-client-key` on the Starship host
  # runner.
  # Mint a replacement with:
  #   openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
  #     -keyout client.key -out client.crt -days 3650 -subj "/CN=forgejo-ci"
  certificate = ../../../workloads/ci-client.crt;

  # Derived from the projects the importing host preseed, so the certificate
  # scope cannot drift from the host's own services/incus.nix.
  projects = lib.concatStringsSep "," (map (p: p.name) config.virtualisation.incus.preseed.projects);

  inherit (import ./incus-trust.nix { inherit pkgs; }) mkIncusTrustService;
in
mkIncusTrustService {
  name = "forgejo-ci";
  inherit certificate;
  predicate = ''
    any(.[];
      .fingerprint == $fp
      and .restricted == true
      and ((.projects // []) | sort) == ${
        builtins.toJSON (lib.sort (a: b: a < b) (lib.splitString "," projects))
      }
    )
  '';
  addArgs = [
    "--restricted"
    "--projects"
    projects
  ];
}
