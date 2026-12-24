{
  lib,
  pkgs,
  config,
  ...
}:
let
  bridge = (import ../../platform.nix).hosts.tiny1.bridge;
  bridgePrefix = lib.concatStringsSep "." (lib.init (lib.splitString "." bridge.gateway));
in
{
  fileSystems."/persist".enable = lib.mkForce false;
  environment.persistence."/persist".directories = lib.mkForce [ ];

  sops.age.keyFile = lib.mkForce "/persist/etc/sops/age.key";

  sops.secrets."samba-passwords/bryan" = {
    sopsFile = ./secrets/samba.yaml;
    restartUnits = [ "update-samba-passwords.service" ];
  };
  sops.secrets."samba-passwords/renee" = {
    sopsFile = ./secrets/samba.yaml;
    restartUnits = [ "update-samba-passwords.service" ];
  };

  # Add users just for samba authentication
  users.groups.samba = {
    gid = 998;
  };
  users.groups.syncthing = {
    gid = 237;
  };
  users.users = {
    bryan = {
      name = "bryan";
      isSystemUser = true;
      group = "samba";
      uid = 999;
    };
    renee = {
      name = "renee";
      isSystemUser = true;
      group = "samba";
      uid = 997;
    };
    syncthing = {
      name = "syncthing";
      isSystemUser = true;
      group = "syncthing";
      uid = 237;
    };
  };

  systemd.tmpfiles.rules = [
    "d /srv/tm_share 2775 renee samba - -"
  ];

  # Set Samba passwords via shell script
  # If this fails for some reason, re-run the service
  # incus exec samba -- systemctl start update-samba-passwords
  # Or, set password for samba users manually
  # incus exec samba -- smbpasswd -a bryan
  systemd.services.update-samba-passwords = {
    script = ''
      set -euo pipefail

      # Wait for samba to be ready
      while ! ${pkgs.samba}/bin/pdbedit -L >/dev/null 2>&1; do
        echo "Waiting for samba to be ready..."
        sleep 1
      done

      shopt -s nullglob
      for file in /run/secrets/samba-passwords/*; do
        user=$(basename "$file")
        password=$(${pkgs.coreutils}/bin/cat "$file")

        echo "Processing user: $user"

        # Add user if they don't exist, otherwise just update password
        if ! ${pkgs.samba}/bin/pdbedit -L -u "$user" >/dev/null 2>&1; then
          echo "Adding new samba user: $user"
          printf '%s\n%s\n' "$password" "$password" | ${pkgs.samba}/bin/smbpasswd -L -a -s "$user"
        else
          echo "Updating password for existing samba user: $user"
          printf '%s\n%s\n' "$password" "$password" | ${pkgs.samba}/bin/smbpasswd -L -s "$user"
        fi

        if [ $? -eq 0 ]; then
          echo "Successfully updated password for user: $user"
        else
          echo "Failed to update password for user: $user"
        fi
      done
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    after = [ "samba-smbd.service" ];
    wants = [ "samba-smbd.service" ];
    wantedBy = [ "multi-user.target" ];
  };

  services.samba = {
    enable = true;
    nmbd.enable = false;
    openFirewall = true;
    settings = {
      global = {
        # netbios name should match hostname that server is accessed from
        "netbios name" = "tiny1";
        "server string" = "samba";
        "hosts allow" = [
          "${bridgePrefix}."
          "192.168.1."
          "127."
          "100."
        ];
        "hosts deny" = [ "ALL" ];
        "server role" = "standalone server";
        "smb encrypt" = "desired";
        "max log size" = 50;
        # disable printer support
        "load printers" = "no";
        printing = "bsd";
        "printcap name" = "/dev/null";
        "disable spoolss" = "yes";
        "show add printer wizard" = "no";
      };
      hyshka = {
        path = "/mnt/storage/hyshka";
        "valid users" = "bryan";
        "force user" = "syncthing";
        browseable = "yes";
        writeable = "yes";
        "read only" = "no";
        "guest ok" = "no";
        comment = "hyshka home folder";
      };
      tm_share = {
        path = "/srv/tm_share";
        "valid users" = "renee";
        public = "no";
        writeable = "yes";
        "force user" = "renee";
        # Below are the most important for macOS compatibility
        "fruit:aapl" = "yes";
        "fruit:time machine" = "yes";
        "fruit:copyfile" = "yes";
        "vfs objects" = "catia fruit streams_xattr";
      };
    };
  };

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet samba-smbd || fail "samba-smbd is not active"
    listening="$(${pkgs.iproute2}/bin/ss -ltnH 'sport = :445')"
    [ -n "$listening" ] || fail "samba SMB port 445 is not listening"
  '';
}
