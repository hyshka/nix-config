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
  # The package's own OpenCode pin: the managed server and the wrapper PATH then
  # run the same build, instead of two OpenCode versions in one image.
  opencode = inputs.openchamber.packages.${pkgs.stdenv.hostPlatform.system}.opencode-cli;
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
  funes = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.funes;
  # One interpreter for every uvx tool; uv must never fetch its own.
  uvEnv = {
    UV_PYTHON = "${pkgs.python3}/bin/python3";
    UV_PYTHON_DOWNLOADS = "never";
  };
in
{
  imports = [
    inputs.openchamber.nixosModules.default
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
    betterleaks
    uncomment
    commitizen
    sqlite # funes
    bun # funes
    nodejs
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
  };

  sops.secrets.forgejo-cli-token = {
    sopsFile = ./secrets/openchamber.yaml;
    owner = "openchamber";
    group = "openchamber";
    mode = "0400";
  };

  # sudo tailscale serve --bg --https=10000 http://localhost:8888
  # https://github.com/openchamber/openchamber
  services.openchamber = {
    enable = true;
    port = 3000;
    host = "0.0.0.0";
    uiPasswordFile = config.sops.secrets.openchamber-password-file.path;
    # Run as the static account: its HOME holds the persisted state and the
    # sops-installed SSH key, which the module's dynamic-user default hides.
    user = "openchamber";
  };

  # nix for running local builds
  nix = {
    enable = lib.mkForce true;
    settings = {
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

  # The official module runs the service as an existing account but does not
  # create it; a dynamic user would lose the persisted state and sops keys.
  # Home is set so system-user SSH does not default to /var/empty/.ssh.
  # System users default to pkgs.shadow (nologin); give it a usable shell.
  users.users.openchamber = {
    isSystemUser = true;
    uid = 998;
    group = "openchamber";
    home = "/var/lib/openchamber";
    shell = pkgs.bashInteractive;
  };
  users.groups.openchamber.gid = 998;

  environment.variables = uvEnv;

  systemd.services.openchamber = {
    serviceConfig.StateDirectory = "openchamber";
    environment = {
      # Expose system packages (incl. nix) on the sealed systemd PATH.
      PATH = lib.mkForce "/run/current-system/sw/bin";
      # Terminal/agent shells read $SHELL before falling back to /bin/sh.
      SHELL = lib.getExe pkgs.bashInteractive;
      # Openchamber can't resolve custom binary on its own
      OPENCODE_BINARY = lib.getExe opencode;
    }
    // uvEnv;
    after = [ "sops-install-secrets.service" ];
    wants = [ "sops-install-secrets.service" ];
    serviceConfig.ExecStartPre = [
      (pkgs.writeShellScript "openchamber-ssh-pre" ''
        set -eu
        install -d -m 0700 -o openchamber -g openchamber /var/lib/openchamber/.ssh
        install -m 0600 -o openchamber -g openchamber ${openchamberPublicKeyFile} /var/lib/openchamber/.ssh/id_ed25519.pub
        rm -f /var/lib/openchamber/.ssh/id_ed25519
        ln -s ${config.sops.secrets.openchamber-ssh-key.path} /var/lib/openchamber/.ssh/id_ed25519
      '')
      (pkgs.writeShellScript "openchamber-forgejo-pre" ''
        set -eu
        umask 077
        runtime=/run/openchamber/forgejo-cli
        keys=$runtime/keys.json
        state=/var/lib/openchamber/.local/share/forgejo-cli
        install -d -m 0700 "$runtime"
        ${pkgs.jq}/bin/jq -n \
          --arg token "$(cat ${config.sops.secrets.forgejo-cli-token.path})" \
          --arg host "code.home.hyshka.com" \
          '{hosts: {($host): {type: "Application", token: $token}}, aliases: {($host + ":2222"): $host}, default_ssh: [$host]}' \
          > "$keys"
        install -d -m 0700 /var/lib/openchamber/.local/share
        rm -rf -- "$state"
        ln -s "$runtime" "$state"
      '')
    ];
  };

  networking.firewall.allowedTCPPorts = [ 3000 ];

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/openchamber"
    ];
  };

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet openchamber || fail "openchamber is not active"
    response="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 http://127.0.0.1:3000/health)" || fail "openchamber health request failed"
    ${pkgs.jq}/bin/jq -e '.status == "ok" and .isOpenCodeReady == true' <<< "$response" > /dev/null || fail "openchamber is not ready"
  '';
}
