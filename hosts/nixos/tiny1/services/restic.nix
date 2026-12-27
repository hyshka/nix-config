{
  config,
  pkgs,
  ...
}:
{
  environment.systemPackages = with pkgs; [ restic ];

  sops.secrets = {
    restic_password = { };
    restic_environmentFile = { };
  };

  services.restic.backups.hyshka = {
    passwordFile = config.sops.secrets.restic_password.path;
    environmentFile = config.sops.secrets.restic_environmentFile.path;
    initialize = true;
    extraBackupArgs = [
      "--no-scan" # disable backup progress estimation to reduce I/O
    ];
    runCheck = true;
    paths = [
      "/etc/ssh"
      "/mnt/storage/hyshka"
      "/var/lib/nixos"
      "/var/lib/private/seaweedfs"
      "/mnt/storage/immich"
      # Persisted container data
      "/var/lib/incus/storage-pools/default/custom/"
    ];
    exclude = [
      ".snapshots"
      ".Trash-1000"
      "/mnt/storage/immich/encoded-video"
      "/mnt/storage/immich/thumbs"
      "/var/lib/incus/storage-pools/default/custom/lab-gpu_jellyfin-persist/config/cache"
      "/var/lib/incus/storage-pools/default/custom/lab-gpu_jellyfin-persist/config/data/data/trickplay"
      "/var/lib/incus/storage-pools/default/custom/lab-gpu_jellyfin-persist/config/transcodes"
      # Only backup paperless-export
      "/var/lib/incus/storage-pools/default/custom/lab-default_paperless-media"
    ];
    repository = "s3:s3.us-west-000.backblazeb2.com/storage-hyshka";
    timerConfig = {
      OnCalendar = "03:00";
      Persistent = true;
    };
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 5"
      "--keep-monthly 12"
      "--keep-yearly 2"
    ];
  };

  systemd.services.restic-check-data = {
    description = "Restic data integrity check";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      RESTIC_REPOSITORY = config.services.restic.backups.hyshka.repository;
      RESTIC_PASSWORD_FILE = config.sops.secrets.restic_password.path;
      RESTIC_CACHE_DIR = "/var/cache/restic-backups-hyshka";
    };
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = config.sops.secrets.restic_environmentFile.path;
    };
    script = ''
      set -eu
      now=$(${pkgs.coreutils}/bin/date +%s)
      subset=$(( (now / 86400 % 28) + 1 ))
      metrics=/var/lib/prometheus-node-exporter-text-files/restic-data-check.prom
      ${pkgs.coreutils}/bin/install -d -m 0775 /var/lib/prometheus-node-exporter-text-files
      status=0
      ${pkgs.restic}/bin/restic check --retry-lock=2h --read-data-subset="$subset/28" || status=$?
      if [ "$status" -eq 11 ] || [ "$status" -ge 128 ]; then
        echo "check deferred (locked or interrupted)" >&2
        exit 0
      fi
      if [ "$status" -eq 0 ]; then
        printf 'restic_data_check_success 1\nrestic_data_check_last_success_timestamp %s\n' "$now" > "$metrics.tmp"
      else
        printf 'restic_data_check_success 0\n' > "$metrics.tmp"
        if [ -f "$metrics" ]; then
          ${pkgs.gnugrep}/bin/grep '^restic_data_check_last_success_timestamp ' "$metrics" >> "$metrics.tmp" || true
        fi
      fi
      ${pkgs.coreutils}/bin/mv "$metrics.tmp" "$metrics"
      exit "$status"
    '';
  };

  systemd.timers.restic-check-data = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "06:30";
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
      RESTIC_CACHE_DIR = "/var/cache/restic-backups-hyshka";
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
      ${pkgs.restic}/bin/restic restore latest --host ${config.networking.hostName} --include /var/lib/nixos --target "$target" --retry-lock=2h || status=$?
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
      OnCalendar = "*-*-15 04:00";
      Persistent = true;
    };
  };
}
