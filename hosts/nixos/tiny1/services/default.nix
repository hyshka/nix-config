{
  imports = [
    ./media.nix
    ./restic.nix
    ./seaweedfs.nix
    ../../../../infra/samba/host.nix
    ./snapraid.nix
    ./syncthing.nix
    ./acme.nix
    ./grafana
    ./incus.nix
  ];
}
