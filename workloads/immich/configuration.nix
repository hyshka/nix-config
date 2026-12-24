{
  config,
  lib,
  pkgs,
  ...
}:
let
  bridge = (import ../../platform.nix).hosts.tiny1.bridge;
  bridgeSubnet = "${lib.concatStringsSep "." (lib.init (lib.splitString "." bridge.gateway))}.0/${lib.last (lib.splitString "/" bridge.ipv4)}";
in
{
  # Manual backup on NixOS host
  # sudo -u postgres pg_dumpall --clean --if-exists --username=postgres | gzip > "../immich-dump.sql.gz"
  # Restore backup
  # incus exec --user 71 immich -- psql -U immich -W -d immich
  # sudo gunzip --stdout "/mnt/storage/immich/backups/immich-db-backup-1745049600009.sql.gz" \
  # | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
  # | incus exec --user 998 immich -- psql --dbname=immich --username=immich

  # Move database to custom volume
  # 1. incus storage volume create default immich_db
  # 2. attach to tmp path: incus storage volume attach default immich_db immich /mnt/immich_db/
  # 3. stop services
  # 4. copy data: incus exec immich -- cp -r /var/lib/postgresql/* /mnt/immich_db/
  # 5. backup: incus exec immich -- mv /var/lib/postgresql /postgresql_bak
  # 6. incus config device set immich immich_db path=/var/lib/postgresql
  # 7. start services
  # 8. incus exec immich -- rm -rf /postgresql_bak

  # allow metrics ports
  networking.firewall.allowedTCPPorts = [
    8091
    8092
  ];

  sops.age.keyFile = lib.mkForce "/persist/etc/sops/age.key";

  sops.secrets.secretsFile = {
    sopsFile = ./secrets/immich.yaml;
  };

  # Database backups are taken nightly at 2am
  # /mnt/storage/immich/backups
  # Ref: https://immich.app/docs/administration/backup-and-restore
  services.immich = {
    enable = true;
    openFirewall = true;
    # Original media stored in library, upload, and profile subdirectories
    mediaLocation = "/mnt/storage/immich/";
    secretsFile = config.sops.secrets.secretsFile.path;
    host = "0.0.0.0";
    # https://immich.app/docs/install/environment-variables
    environment = {
      IMMICH_TRUSTED_PROXIES = "127.0.0.1,${bridgeSubnet}";
      IMMICH_METRICS = "true";
      IMMICH_TELEMETRY_INCLUDE = "all"; # enable prometheus metrics
      IMMICH_API_METRICS_PORT = "8091";
      IMMICH_MICROSERVICES_METRICS_PORT = "8092";
    };
    # Fix /var/empty permission issues
    # Ref: https://github.com/nixos/nixpkgs/issues/418799
    machine-learning.environment = {
      HF_XET_CACHE = "/var/cache/immich/huggingface-xet";
    };
  };

  # pin uid/gid for dynamic user so we don't need to change the container idmap
  users.users.immich.uid = 999;
  users.groups.immich.gid = 999;

  # Hardware Accelerated Transcoding
  users.users.immich.extraGroups = [
    "video"
    "render"
  ];

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet postgresql || fail "postgresql is not active"
    ${config.systemd.package}/bin/systemctl is-active --quiet redis-immich || fail "redis-immich is not active"
    ${config.systemd.package}/bin/systemctl is-active --quiet immich-server || fail "immich-server is not active"
    ${config.systemd.package}/bin/systemctl is-active --quiet immich-machine-learning || fail "immich-machine-learning is not active"
    status="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 --output /dev/null --write-out '%{http_code}' http://127.0.0.1:2283/api/server/ping)"
    [ "$status" = "200" ] || fail "immich-server ping returned HTTP $status"
    status="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 --output /dev/null --write-out '%{http_code}' http://127.0.0.1:3003/ping)"
    [ "$status" = "200" ] || fail "immich-machine-learning ping returned HTTP $status"
  '';
}
