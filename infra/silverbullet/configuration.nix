{
  config,
  lib,
  ...
}:
{
  networking.firewall.allowedTCPPorts = [ 3000 ];

  sops.age.keyFile = lib.mkForce "/persist/etc/sops/age.key";
  sops.secrets.SB_USER = {
    sopsFile = ./secrets/silverbullet.yaml;
  };
  sops.templates."environmentFile".content = ''
    SB_USER = "${config.sops.placeholder.SB_USER}"
  '';

  virtualisation.oci-containers.containers.silverbullet = {
    image = "ghcr.io/silverbulletmd/silverbullet:2.11.0";
    ports = [ "0.0.0.0:3000:3000" ];
    volumes = [ "/var/lib/silverbullet:/space" ];
    environmentFiles = [ config.sops.templates.environmentFile.path ];
  };
}
