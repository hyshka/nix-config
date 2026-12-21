{
  config,
  pkgs,
  ...
}:
{
  environment.systemPackages = [ pkgs.restic ];

  sops.secrets = {
    restic_password = { };
    restic_environmentFile = { };
  };

  services.restic.backups.hyshka = {
    passwordFile = config.sops.secrets.restic_password.path;
    environmentFile = config.sops.secrets.restic_environmentFile.path;
    initialize = true;
    extraBackupArgs = [
      "--no-scan"
      "--retry-lock=30m"
    ];
    runCheck = true;
    paths = [
      "/etc/ssh"
      "/var/lib/incus/storage-pools/default/custom/"
    ];
    exclude = [
      "/var/lib/incus/storage-pools/default/custom/lab-ai_ai-persist/var/lib/private/ollama/models"
    ];
    repository = "s3:s3.us-west-000.backblazeb2.com/storage-hyshka";
    timerConfig = {
      OnCalendar = "04:20";
      Persistent = true;
    };
  };

  systemd.services.restic-restore-test = {
    description = "Restic restore verification";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      RESTIC_REPOSITORY = config.services.restic.backups.hyshka.repository;
      RESTIC_PASSWORD_FILE = config.sops.secrets.restic_password.path;
    };
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = config.sops.secrets.restic_environmentFile.path;
    };
    script = ''
      set -eu
      now=$(${pkgs.coreutils}/bin/date +%s)
      target=$(${pkgs.coreutils}/bin/mktemp -d /var/tmp/restic-restore-test.XXXXXX)
      trap '${pkgs.coreutils}/bin/rm -rf "$target"' EXIT
      metrics=/var/lib/prometheus-node-exporter-text-files/restic-restore-test.prom
      ${pkgs.coreutils}/bin/install -d -m 0775 /var/lib/prometheus-node-exporter-text-files
      status=0
      ${pkgs.restic}/bin/restic restore latest --host ${config.networking.hostName} --include /var/lib/incus/storage-pools/default/custom/ --target "$target" --retry-lock=2h || status=$?
      files=0
      bytes=0
      if [ "$status" -eq 0 ]; then
        files=$(${pkgs.findutils}/bin/find "$target" -type f | ${pkgs.coreutils}/bin/wc -l)
        bytes=$(${pkgs.findutils}/bin/find "$target" -type f -printf '%s\n' | ${pkgs.gawk}/bin/awk '{ total += $1 } END { print total + 0 }')
        if [ "$files" -eq 0 ]; then
          echo "restore produced no content" >&2
          status=1
        fi
      fi
      if [ "$status" -eq 0 ]; then
        printf 'restic_restore_success 1\nrestic_restore_last_success_timestamp %s\nrestic_restore_files %s\nrestic_restore_bytes %s\n' "$now" "$files" "$bytes" > "$metrics.tmp"
      else
        printf 'restic_restore_success 0\n' > "$metrics.tmp"
        if [ -f "$metrics" ]; then
          ${pkgs.gnugrep}/bin/grep '^restic_restore_last_success_timestamp ' "$metrics" >> "$metrics.tmp" || true
        fi
      fi
      ${pkgs.coreutils}/bin/mv "$metrics.tmp" "$metrics"
      exit "$status"
    '';
  };

  systemd.timers.restic-restore-test = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-15 04:40";
      Persistent = true;
    };
  };
}
