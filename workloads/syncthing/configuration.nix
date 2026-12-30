{
  lib,
  config,
  pkgs,
  ...
}:
{
  networking.firewall.allowedTCPPorts = [ 8384 ];

  sops.secrets = {
    syncthing_key = {
      sopsFile = ./secrets/syncthing.yaml;
      owner = config.services.syncthing.user;
      group = config.services.syncthing.group;
    };
    syncthing_cert = {
      sopsFile = ./secrets/syncthing.yaml;
      owner = config.services.syncthing.user;
      group = config.services.syncthing.group;
    };
    syncthing_gui_password = {
      sopsFile = ./secrets/syncthing.yaml;
      owner = config.services.syncthing.user;
      group = config.services.syncthing.group;
    };
  };

  services.syncthing = {
    enable = true;
    guiAddress = "0.0.0.0:8384";
    guiPasswordFile = config.sops.secrets.syncthing_gui_password.path;
    overrideDevices = true;
    overrideFolders = true;
    key = config.sops.secrets.syncthing_key.path;
    cert = config.sops.secrets.syncthing_cert.path;
    settings = {
      gui.user = "hyshka";
      defaults.folder = {
        path = "/mnt/storage/hyshka/";
        type = "receiveonly";
      };
      devices = {
        "starship" = {
          id = "Y5NGEPL-5ZSFMIJ-DR2NZZD-EYVGP7J-AZ4M2LY-ER7BZ4J-SXUNYVA-L2IJKQB";
        };
        "bryan-pixel4" = {
          id = "IUO5O7L-5CKMEZQ-4USKX7X-JTFZHZZ-3V6CBZE-4PQHMEU-TZXE7YN-FEDYMA2";
        };
        "rg353ps" = {
          id = "U4UPYDR-LVN7VTQ-3SOLQWP-QJFRKKN-IWGOXZR-2YOFOZL-OFEGGYA-ZMC6HAS";
        };
        "renee-pixel7a" = {
          id = "KRD7T33-N5HKRSI-SA6NVWO-5D5ACZQ-5KD4SSU-MVFZZ3K-OOJA6BF-KWP4UA3";
        };
        "ashyn" = {
          id = "YPGYO6J-3JUHLKP-ZHGEUFE-WCG2VWT-KHQ3HGV-MMSGGZF-2WXXVMC-6DT2ZQA";
        };
      };
      folders = {
        "Ansel" = {
          id = "euawy-suaeu";
          path = "/mnt/storage/hyshka/Ansel";
          devices = [ "starship" ];
          type = "receiveonly";
        };
        "Darktable" = {
          id = "4harq-seslg";
          path = "/mnt/storage/hyshka/Darktable";
          devices = [ "starship" ];
          type = "receiveonly";
        };
        "Music" = {
          id = "ijjkj-sfe6a";
          path = "/mnt/storage/hyshka/Music";
          devices = [ "starship" ];
          type = "receiveonly";
        };
        "Documents" = {
          id = "vzqdy-afqjw";
          path = "/mnt/storage/hyshka/Documents";
          devices = [ "starship" ];
          type = "receiveonly";
        };
        "Work" = {
          id = "dwgeq-drahv";
          path = "/mnt/storage/hyshka/work";
          devices = [ "starship" ];
          type = "receiveonly";
        };
        "Roms" = {
          id = "xgy3x-u2fhw";
          path = "/mnt/storage/hyshka/Roms/";
          devices = [
            "starship"
            "rg353ps"
          ];
          type = "receiveonly";
        };
        "Seedvault" = {
          id = "0w0v9-2amat";
          path = "/mnt/storage/hyshka/Seedvault";
          devices = [ "bryan-pixel4" ];
          type = "receiveonly";
        };
        "Logseq" = {
          id = "uogke-lyndg";
          path = "/mnt/storage/hyshka/Logseq";
          devices = [
            "ashyn"
            "starship"
            "bryan-pixel4"
          ];
          type = "receiveonly";
        };
      };
    };
  };

  environment.persistence."/persist".directories = [ "/var/lib/syncthing" ];

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet syncthing || fail "syncthing is not active"
    response="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 http://127.0.0.1:8384/rest/noauth/health)" || fail "syncthing health request failed"
    ${pkgs.jq}/bin/jq -e '.status == "OK"' <<< "$response" > /dev/null || fail "syncthing health endpoint is not OK"
  '';
}
