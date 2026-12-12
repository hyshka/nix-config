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
    paths = [ "/etc/ssh" ];
    repository = "s3:s3.us-west-000.backblazeb2.com/storage-hyshka";
    timerConfig = {
      OnCalendar = "04:20";
      Persistent = true;
    };
  };
}
