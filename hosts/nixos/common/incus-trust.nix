{ pkgs }:
{
  mkIncusTrustService =
    {
      name,
      certificate,
      predicate,
      addArgs ? [ ],
    }:
    {
      systemd.services."${name}-trust" = {
        description = "Trust the ${name} client certificate";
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

          trusted() {
            $incus config trust list --format=json \
              | $jq -e --arg fp "$fingerprint" '${predicate}' >/dev/null
          }

          if trusted; then
            echo "${name} $fingerprint is trusted"
            exit 0
          fi

          stale=$($incus config trust list --format=json \
            | $jq -r --arg fp "$fingerprint" \
                '.[] | select(.fingerprint == $fp or .name == "${name}") | .fingerprint' \
            | ${pkgs.coreutils}/bin/sort -u)
          for entry in $stale; do
            echo "removing stale trust entry $entry"
            $incus config trust remove "$entry"
          done

          echo "trusting ${name} $fingerprint"
          $incus config trust add-certificate ${certificate} \
            --name ${name} ${pkgs.lib.escapeShellArgs addArgs}

          trusted || {
            echo "${name} $fingerprint is not trusted after add-certificate" >&2
            exit 1
          }
        '';
      };
    };
}
