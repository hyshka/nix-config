{
  imports = [
    ./media.nix
    ./restic.nix
    ./seaweedfs.nix
    ./niks3.nix
    ../../../../workloads/samba/host.nix
    ./snapraid.nix
    ./acme.nix
    ./grafana
    ./incus.nix
  ];
}
