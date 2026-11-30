{ pkgs, ... }:
let
  # Mint a replacement with:
  #   openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -sha384 \
  #     -keyout metrics.key -out prometheus-metrics.crt -nodes -days 3650 \
  #     -subj "/CN=prometheus-metrics"
  certificate = ./prometheus-metrics.crt;
in
{
  systemd.services.incus-metrics-trust = {
    description = "Trust the Prometheus metrics client certificate";
    wantedBy = [ "incus.service" ];
    wants = [ "incus-preseed.service" ];
    after = [
      "incus.service"
      "incus-preseed.service"
    ];
    bindsTo = [ "incus.service" ];
    partOf = [ "incus.service" ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      incus=${pkgs.incus}/bin/incus
      jq=${pkgs.jq}/bin/jq
      $incus admin waitready

      fingerprint=$(${pkgs.openssl}/bin/openssl x509 -in ${certificate} -noout -fingerprint -sha256 \
        | ${pkgs.gnused}/bin/sed -e 's/^.*=//' -e 's/://g' \
        | ${pkgs.coreutils}/bin/tr 'A-Z' 'a-z')

      if $incus config trust list --format=json \
          | $jq -e --arg fp "$fingerprint" \
              'any(.[]; .fingerprint == $fp and .type == "metrics")' >/dev/null; then
        echo "prometheus-metrics $fingerprint is trusted"
        exit 0
      fi

      stale=$($incus config trust list --format=json \
        | $jq -r --arg fp "$fingerprint" \
            '.[] | select(.fingerprint == $fp or .name == "prometheus-metrics") | .fingerprint' \
        | ${pkgs.coreutils}/bin/sort -u)
      for entry in $stale; do
        echo "removing stale trust entry $entry"
        $incus config trust remove "$entry"
      done

      echo "trusting prometheus-metrics $fingerprint"
      $incus config trust add-certificate ${certificate} --name prometheus-metrics --type=metrics
    '';
  };
}
