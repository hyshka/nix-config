{
  config,
  pkgs,
  ...
}:
let
  textfileDir = "/var/lib/prometheus-node-exporter-text-files";
in
{
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
    config.services.prometheus.exporters.node.port
    config.services.adguard-exporter.port
  ];

  sops.secrets.adguard_exporter_password = {
    owner = "adguard-exporter";
    group = "adguard-exporter";
    mode = "0400";
    restartUnits = [ "adguard-exporter.service" ];
  };

  services.adguard-exporter = {
    enable = true;
    address = "http://${config.services.adguardhome.settings.http.address}";
    passwordFile = config.sops.secrets.adguard_exporter_password.path;
    listenAddress = "0.0.0.0";
  };

  services.prometheus.exporters.node = {
    enable = true;
    listenAddress = "0.0.0.0";
    enabledCollectors = [ "systemd" ];
    extraFlags = [ "--collector.textfile.directory=${textfileDir}" ];
  };

  systemd.tmpfiles.rules = [
    "d ${textfileDir} 0775 root root -"
  ];

  system.activationScripts.node-exporter-system-version.text = ''
    ${pkgs.coreutils}/bin/install -d -m 0775 ${textfileDir}
    (
      cd ${textfileDir} || exit 1
      (
        echo -n "system_version ";
        readlink /nix/var/nix/profiles/system | cut -d- -f2
      ) > system-version.prom.next
      ${pkgs.coreutils}/bin/mv system-version.prom.next system-version.prom
    )
  '';

  systemd.services.rpi-health = {
    description = "Write Raspberry Pi health metrics";
    serviceConfig.Type = "oneshot";
    script = ''
      dir=${textfileDir}
      ok=1
      mmc=0

      ${pkgs.coreutils}/bin/install -d -m 0775 "$dir" || ok=0

      if lines="$(${pkgs.util-linux}/bin/dmesg 2>/dev/null)"; then
        mmc="$(printf '%s\n' "$lines" | ${pkgs.gnugrep}/bin/grep -cE 'mmc0.*(error|timeout)' || true)"
        case "$mmc" in
          "" | *[!0-9]*) mmc=0; ok=0 ;;
        esac
      else
        ok=0
      fi

      ${pkgs.coreutils}/bin/cat > "$dir/rpi.prom.next" <<EOF
      # HELP rpi_mmc0_messages dmesg lines reporting an SD card error
      # TYPE rpi_mmc0_messages gauge
      rpi_mmc0_messages $mmc
      # HELP rpi_health_ok 1 when every rpi-health source was read
      # TYPE rpi_health_ok gauge
      rpi_health_ok $ok
      EOF

      ${pkgs.coreutils}/bin/mv "$dir/rpi.prom.next" "$dir/rpi.prom"
      exit 0
    '';
  };

  systemd.timers.rpi-health = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*:0/5";
  };
}
