{
  inputs,
  pkgs,
  ...
}:
{
  imports = [
    inputs.hardware.nixosModules.common-pc-ssd
    inputs.hardware.nixosModules.common-cpu-intel-cpu-only
    inputs.hardware.nixosModules.common-gpu-intel

    ./hardware-configuration.nix

    ../common/global
    ../common/nixremote.nix
    ../common/appliance.nix
    ../common/users/hyshka/appliance.nix
    ../../common/zram-metrics.nix
    ../../common/node-exporter-version.nix

    ./services
  ];

  networking = {
    hostName = "tiny1";
    useNetworkd = true; # required for incus
  };

  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 5;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.memtest86.enable = true;
  boot.loader.systemd-boot.extraFiles."efi/memtest86/memtest-autosave.efi" =
    pkgs.memtest86plus-autosave.efi;
  boot.loader.systemd-boot.extraEntries."memtest86-autosave.conf" = ''
    title  Memtest86+ autosave
    efi    /efi/memtest86/memtest-autosave.efi
    sort-key o_memtest86_autosave
    options nopause nobigstatus maxpasses=0
  '';
  boot.tmp.cleanOnBoot = true;

  boot.kernelModules = [ "wireguard" ];

  boot.kernelParams = [
    "i915.enable_guc=2"
    "i915.enable_fbc=1"
    "i915.enable_psr=2"
    "oops=panic"
    "panic=10"
  ];

  hardware.intelgpu = {
    computeRuntime = "legacy";
    vaapiDriver = "intel-media-driver";
  };

  systemd.settings.Manager = {
    RuntimeWatchdogSec = "30s";
    RebootWatchdogSec = "30s";
  };

  environment.systemPackages = with pkgs; [
    # mergerfs tools
    mergerfs
    mergerfs-tools
    fuse

    # btrfs tools
    btrfs-progs
    snapper

    # disk tools
    nvme-cli

    # for intel_gpu_top
    intel-gpu-tools
    libva-utils

    # misc utils
    glibc # ldd, sprof
  ];

  sops.defaultSopsFile = ./secrets.yaml;

  system.stateVersion = "23.11";
}
