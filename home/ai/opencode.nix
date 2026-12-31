{
  inputs,
  pkgs,
  config,
  lib,
  ...
}:
{
  sops.secrets.grafana_service_account_token = {
    sopsFile = ../secrets.yaml;
  };

  home.packages = [
    pkgs.wl-clipboard
    pkgs.mcp-nixos
    pkgs.mcp-grafana
  ];

  programs.opencode = {
    enable = true;
    package = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
    context = ./base.md;
    settings = {
      share = "disabled";
      autoupdate = false;
      model = "opencode-go/deepseek-v4.1-flash";
      small_model = "ollama/qwen3.5:2b-nothink";
      plugins = [
        "superpowers@git+https://github.com/obra/superpowers.git"
      ];
      formatter = {
        nixfmt = {
          command = [
            "nix"
            "fmt"
            "$FILE"
          ];
          extensions = [
            ".nix"
          ];
        };
      };
      mcp = {
        context7 = {
          type = "remote";
          url = "https://mcp.context7.com/mcp";
          headers = {
            CONTEXT7_API_KEY = "{env:CONTEXT7_API_KEY}";
          };
          enabled = true;
        };
        nixos = {
          type = "local";
          command = [
            "${lib.getExe pkgs.mcp-nixos}"
            "--"
          ];
          enabled = true;
        };
        gh_grep = {
          type = "remote";
          url = "https://mcp.grep.app";
          enabled = true;
        };
        grafana = {
          type = "local";
          command = [
            "${lib.getExe pkgs.mcp-grafana}"
          ];
          enabled = true;
          environment = {
            GRAFANA_URL = "https://grafana.home.hyshka.com/";
            GRAFANA_SERVICE_ACCOUNT_TOKEN = "{file:${config.sops.secrets.grafana_service_account_token.path}}";
          };
        };
      };
    };
  };
}
