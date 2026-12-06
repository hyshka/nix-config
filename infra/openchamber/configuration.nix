{
  config,
  lib,
  inputs,
  pkgs,
  ...
}:
let
  openchamberPublicKeyFile = pkgs.writeText "openchamber_ed25519.pub" (
    builtins.readFile ./openchamber.pub
  );
  # OpenCode 2: llm-agents ships both lines (`opencode` = 1.x, `opencode2` = 2.x).
  # OpenChamber 2.x requires OpenCode 2.
  opencode = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
  # funes-opencode reads a project's sessions through OpenCode's own process. A server
  # OpenChamber manages writes no service registration, so the bundle carries a patch that
  # falls back to this process's bind and password.
  opencodeFunes = pkgs.applyPatches {
    name = "opencode-funes-0.3.0";
    src = pkgs.fetchFromGitHub {
      owner = "balcsida";
      repo = "opencode-funes";
      rev = "v0.3.0";
      hash = "sha256-hjk/ubPFTibzi1swn0kpRQLSycspBw8Sz5v6aujEkHI=";
    };
    patches = [ ./opencode-funes-managed-server.patch ];
  };
  # nixpkgs wraps trufflehog with `--add-flags --no-update`, and funes passes `--no-update`
  # itself; trufflehog rejects a repeated flag. Unwrap it and keep the trimmed binaries.
  trufflehogNoFlag = pkgs.trufflehog.overrideAttrs (_: {
    postInstall = ''
      rm $out/bin/{generate,snifftest}
    '';
  });
  # OpenChamber 2.x package (see `openchamber-pkg` in flake.nix); the module
  # comes from the stale `openchamber-nix` flake, but its `package` option is
  # designed to accept a replacement that takes an `opencode` override.
  openchamber = inputs.openchamber-pkg.packages.${pkgs.stdenv.hostPlatform.system}.openchamber;
  funes = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.funes;
  # One interpreter for every uvx tool; uv must never fetch its own.
  uvEnv = {
    UV_PYTHON = "${pkgs.python3}/bin/python3";
    UV_PYTHON_DOWNLOADS = "never";
  };
in
{
  # Build the image before deploying: `nix run .#plan` and `.#apply` realize
  # every `nixosImages` entry through the tofu image-var file. The v2
  # openchamber package is built from the published @openchamber/web npm
  # tarball (fixed-output deps), so no network is needed at build time;
  # sandbox false is kept as a fallback.

  imports = [
    inputs.openchamber-nix.nixosModules.default
  ];

  nix.settings = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://mic92.cachix.org"
      "https://catppuccin.cachix.org"
      "https://cache.numtide.com"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "mic92.cachix.org-1:gi8IhgiT3CYZnJsaW7fxznzTkMUOn1RY4GmXdT/nXYQ="
      "catppuccin.cachix.org-1:noG/4HkbhJb+lUAdKrph6LaozJvAeEEZj4N732IysmU="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
  };

  environment.systemPackages = with pkgs; [
    forgejo-cli
    prek
    jq
    yq-go
    fd
    ast-grep
    sd
    difftastic
    bat
    file
    unzip
    sops
    age
    ssh-to-age
    funes
    opencodeFunes # funes add opencode --from
    trufflehogNoFlag # funes index scan
    sqlite # funes
    bun # funes
    uv # MCP servers
    python3 # system interpreter for uv
    mcp-grafana # MCP servers
  ];

  sops.secrets.openchamber-password-file = {
    sopsFile = ./secrets/openchamber.yaml;
  };

  sops.secrets.openchamber-ssh-key = {
    sopsFile = ./secrets/openchamber.yaml;
    owner = "openchamber";
    group = "openchamber";
    mode = "0600";
    path = "/var/lib/openchamber/.ssh/id_ed25519";
  };

  sops.secrets.forgejo-cli-token = {
    sopsFile = ./secrets/openchamber.yaml;
    owner = "openchamber";
    group = "openchamber";
    mode = "0400";
  };

  # sudo tailscale serve --bg --https=10000 http://localhost:8888
  # https://github.com/x13-me/openchamber-nix
  services.openchamber = {
    enable = true;
    port = 3000;
    host = "0.0.0.0";
    enableWebUI = true;
    lan = true;
    uiPasswordFile = config.sops.secrets.openchamber-password-file.path;
    opencodePackage = opencode;
    package = openchamber;

    # opencodeHost = "http://hostname:4096";  # external OpenCode server (with skipOpencodeStart = true)
    # opencodePort = 4096;  # external OpenCode port (ignored when opencodeHost is set)
    # opencodeHostname = "127.0.0.1";  # bind hostname for the managed OpenCode server
    # skipOpencodeStart = true;  # use the external OpenCode server instead of spawning a managed one
    # verboseRequestLogs = true;  # log every request
    # skipApiCompression = true;  # skip API response compression
    # installCliForUser = false;  # skip putting the CLI on the service account's PATH (needed for LDAP/SSSD users)
    # settings = { };  # freeform attrs -> seeded into $OPENCHAMBER_DATA_DIR/settings.json on first start only (an existing non-empty file is never overwritten; delete it to re-seed)
  };

  # nix for running local builds
  nix = {
    enable = lib.mkForce true;
    settings = {
      accept-flake-config = true;
      trusted-users = [ "openchamber" ];
      # Enable flakes and new 'nix' command
      experimental-features = [
        "nix-command"
        "flakes"
        "ca-derivations"
      ];
    };
  };

  # Populate SSH key
  systemd.tmpfiles.rules = [
    "d /var/lib/openchamber/.ssh 0700 openchamber openchamber - -"
  ];

  # Fix system user ssh defaulting to /var/empty/.ssh/known_hosts
  users.users.openchamber.home = "/var/lib/openchamber";
  # System users default to pkgs.shadow (nologin); give it a usable shell
  users.users.openchamber.shell = pkgs.bashInteractive;

  environment.variables = uvEnv;

  systemd.services.openchamber = {
    environment = {
      # Expose system packages (incl. nix) on the sealed systemd PATH.
      PATH = lib.mkForce "/run/current-system/sw/bin";
      # Terminal/agent shells read $SHELL before falling back to /bin/sh.
      SHELL = lib.getExe pkgs.bashInteractive;
      # Openchamber can't resolve custom binary on its own
      OPENCODE_BINARY = lib.getExe opencode;
    }
    // uvEnv;
    after = [ "sops-nix.service" ];
    # Populate SSH key
    serviceConfig.ExecStartPre = [
      (pkgs.writeShellScript "openchamber-ssh-pre" ''
        install -d -m 0700 -o openchamber -g openchamber /var/lib/openchamber/.ssh
        install -m 0600 -o openchamber -g openchamber ${openchamberPublicKeyFile} /var/lib/openchamber/.ssh/id_ed25519.pub
      '')
      (pkgs.writeShellScript "openchamber-forgejo-pre" ''
        keys=/var/lib/openchamber/.local/share/forgejo-cli/keys.json
        install -d -m 0700 /var/lib/openchamber/.local/share/forgejo-cli
        ${pkgs.jq}/bin/jq -n \
          --arg token "$(cat ${config.sops.secrets.forgejo-cli-token.path})" \
          --arg host "code.home.hyshka.com" \
          '{hosts: {($host): {type: "Application", token: $token}}, aliases: {}, default_ssh: [$host]}' \
          > "$keys"
        chmod 0600 "$keys"
      '')
    ];
  };

  networking.firewall.allowedTCPPorts = [ 3000 ];

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/openchamber"
    ];
  };
}
