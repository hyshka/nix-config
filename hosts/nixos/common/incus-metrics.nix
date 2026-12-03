{ pkgs, ... }:
let
  # Mint a replacement with:
  #   openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -sha384 \
  #     -keyout metrics.key -out prometheus-metrics.crt -nodes -days 3650 \
  #     -subj "/CN=prometheus-metrics"
  certificate = ./prometheus-metrics.crt;

  inherit (import ./incus-trust.nix { inherit pkgs; }) mkIncusTrustService;
in
mkIncusTrustService {
  name = "prometheus-metrics";
  inherit certificate;
  predicate = ''any(.[]; .fingerprint == $fp and .type == "metrics")'';
  addArgs = [ "--type=metrics" ];
}
