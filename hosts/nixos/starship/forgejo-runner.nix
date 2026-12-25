{
  config,
  lib,
  pkgs,
  ...
}:
let
  hostRegistry = import ../../registry.nix;

  hostPackages = with pkgs; [
    bash
    coreutils
    curl
    gawk
    gnused
    nodejs
    wget
    cacert
    nix
  ];

  incusCredentials = [
    "client.crt:${../../../workloads/ci-client.crt}"
    "client.key:${config.sops.secrets.incus-ci-client-key.path}"
  ];

  incusPreStart = ''
    ln -sf "$CREDENTIALS_DIRECTORY/client.crt" "$RUNTIME_DIRECTORY/client.crt"
    ln -sf "$CREDENTIALS_DIRECTORY/client.key" "$RUNTIME_DIRECTORY/client.key"
    install -D -m 0644 ${../../../workloads/starship-server.crt} "$RUNTIME_DIRECTORY/servercerts/starship.crt"
    install -D -m 0644 ${../../../workloads/tiny1-server.crt} "$RUNTIME_DIRECTORY/servercerts/tiny1.crt"
    cat > "$RUNTIME_DIRECTORY/config.yml" <<'EOF'
    default-remote: tiny1
    remotes:
      tiny1:
        addr: ${hostRegistry.tiny1.incusRemote}
        auth_type: tls
        protocol: incus
        public: false
      starship:
        addr: ${hostRegistry.starship.incusRemote}
        auth_type: tls
        protocol: incus
        public: false
    EOF
  '';

  mkRunner =
    {
      name,
      label,
      capacity,
      uuid,
      tokenSecret,
      incus ? false,
      credentials ? [ ],
    }:
    {
      instance = {
        enable = true;
        inherit hostPackages;
        settings = {
          runner = {
            inherit capacity;
            labels = [ label ];
          };
          server.connections.default = {
            url = "https://code.home.hyshka.com/";
            inherit uuid;
          };
        };
        secrets.server.connections.default.token_url = config.sops.secrets.${tokenSecret}.path;
      };

      service = {
        after = [ "sops-install-secrets.service" ];
        wants = [ "sops-install-secrets.service" ];
        serviceConfig = {
          LoadCredential = credentials;
          CapabilityBoundingSet = "";
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          ProtectProc = "invisible";
          InaccessiblePaths = [
            "/var/lib/incus"
            "/home"
          ];
          RestrictAddressFamilies = [
            "AF_UNIX"
            "AF_INET"
            "AF_INET6"
          ];
        }
        // lib.optionalAttrs incus {
          RuntimeDirectory = "forgejo-runner/${name}/incus";
          RuntimeDirectoryMode = "0700";
        };
        preStart = lib.mkIf incus incusPreStart;
      };
    };

  runners = {
    validate = mkRunner {
      name = "validate";
      label = "validate:host";
      capacity = 2;
      uuid = "00000000-0000-4000-8000-000000000001";
      tokenSecret = "forgejo-validate-runner-token";
    };

    tofu = mkRunner {
      name = "tofu";
      label = "tofu:host";
      capacity = 1;
      uuid = "8534b8e5-3b3b-4561-8b0b-039c7b1c53f3";
      tokenSecret = "forgejo-tofu-runner-token";
      incus = true;
      credentials = incusCredentials ++ [
        "aws-access-key:${config.sops.secrets.tofu-s3-access-key.path}"
        "aws-secret-key:${config.sops.secrets.tofu-s3-secret-key.path}"
        "tofu-encryption:${config.sops.secrets.tofu-encryption.path}"
      ];
    };

    publish = mkRunner {
      name = "publish";
      label = "publish:host";
      capacity = 1;
      uuid = "00000000-0000-4000-8000-000000000002";
      tokenSecret = "forgejo-publish-runner-token";
      credentials = [
        "niks3-api-token:${config.sops.secrets.niks3-api-token.path}"
      ];
    };

    upgrade = mkRunner {
      name = "upgrade";
      label = "upgrade:host";
      capacity = 1;
      uuid = "00000000-0000-4000-8000-000000000003";
      tokenSecret = "forgejo-upgrade-runner-token";
      incus = true;
      credentials = incusCredentials;
    };
  };
in
{
  sops.secrets = {
    forgejo-tofu-runner-token = { };
    forgejo-validate-runner-token = { };
    forgejo-publish-runner-token = { };
    forgejo-upgrade-runner-token = { };
    incus-ci-client-key = { };
    niks3-api-token = { };
    tofu-s3-access-key = { };
    tofu-s3-secret-key = { };
    tofu-encryption = { };
  };

  services.forgejo-runner.instances = lib.mapAttrs (_: runner: runner.instance) runners;

  systemd.services = lib.mapAttrs' (
    name: runner: lib.nameValuePair "forgejo-runner-${name}" runner.service
  ) runners;

  nix.settings = {
    max-jobs = 8;
    cores = 4;
  };
}
