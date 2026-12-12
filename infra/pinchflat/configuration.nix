{
  config,
  lib,
  ...
}:
{
  nixpkgs.config.permittedInsecurePackages = [ "pinchflat-2025.9.26" ];

  sops.age.keyFile = lib.mkForce "/persist/etc/sops/age.key";

  sops.secrets.secretsFile = {
    sopsFile = ./secrets/pinchflat.yaml;
  };

  # Create mediacenter group matching host GID for storage access
  users.groups.mediacenter = {
    gid = 13000;
  };

  services.pinchflat = {
    enable = true;
    port = 8945;
    openFirewall = true;
    group = "mediacenter";
    mediaDir = "/downloads";
    secretsFile = config.sops.secrets.secretsFile.path;
    extraConfig = {
      ENABLE_PROMETHEUS = "true";
    };
  };

  users.users.pinchflat.uid = 998;

  # Add pinchflat user to mediacenter group
  users.users.pinchflat.extraGroups = [ "mediacenter" ];
  systemd.services.pinchflat.serviceConfig.UMask = "0002";

  # Persist Pinchflat data
  environment.persistence."/persist" = {
    directories = [
      "/var/lib/pinchflat"
    ];
  };
}
