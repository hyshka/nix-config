{
  config,
  lib,
  pkgs,
  ...
}:
let
  platform = import ../../platform.nix;
in
{
  # Create mediacenter group matching host GID for storage access
  users.groups.mediacenter = {
    gid = platform.ids.mediaGid;
  };

  services.jellyfin = {
    enable = true;
    openFirewall = true;
    user = "jellyfin";
    group = "mediacenter";
    # Use same paths as prior Docker environment to avoid requiring database updates
    configDir = "/config";
    dataDir = "/config/data";
    cacheDir = "/config/cache";
    logDir = "/config/log";
  };

  # Required drivers for VAAPI transcoding on kaby lake
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver
      intel-compute-runtime-legacy1
    ];
  };

  users.users.jellyfin.uid = 999;

  # Add jellyfin user to video and render groups for GPU access
  users.users.jellyfin.extraGroups = [
    "video"
    "render"
    "mediacenter"
  ];

  # Persist Jellyfin data
  environment.persistence."/persist" = {
    directories = [
      "/config"
    ];
  };

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet jellyfin || fail "jellyfin is not active"
    ${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 http://127.0.0.1:8096/health > /dev/null || fail "jellyfin health endpoint failed"
  '';
}
