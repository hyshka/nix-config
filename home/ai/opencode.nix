{
  inputs,
  pkgs,
  config,
  lib,
  ...
}:
{
  sops.secrets.context7_api_key = {
    sopsFile = ../secrets.yaml;
  };

  sops.secrets.grafana_service_account_token = {
    sopsFile = ../secrets.yaml;
  };

  programs.opencode = {
    enable = true;
    package = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
    context = ./base.md;
    extraPackages = [ pkgs.nixfmt ];
    settings = {
      share = "disabled";
      update = "disable";
      model = "opencode-go/deepseek-v4.1-flash";
      providers.ollama.settings.baseURL = "https://ollama.home.hyshka.com/v1";
      agents.title.model = "ollama/qwen3.5:2b-nothink";
      plugins = [
        "${inputs.superpowers}"
        "${inputs.ponytail}/.opencode/plugins"
      ];
      formatter = true;
      permissions = [
        {
          action = "read";
          resource = "*.envrc.local";
          effect = "deny";
        }
        {
          action = "shell";
          resource = "incus *";
          effect = "ask";
        }
        {
          action = "shell";
          resource = "incus -h";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus ls *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus info *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus config show *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus remote list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus project list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus profile list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus storage list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "incus storage volume list *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "./deploy.sh *";
          effect = "ask";
        }
        {
          action = "shell";
          resource = "./deploy.sh build *";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "nh os *";
          effect = "ask";
        }
        {
          action = "shell";
          resource = "nh os build*";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "nh os info";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "nh os repl";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "nh os help";
          effect = "allow";
        }
        {
          action = "shell";
          resource = "nh os dry-activate";
          effect = "allow";
        }
      ];
      mcp.servers = {
        context7 = {
          type = "remote";
          url = "https://mcp.context7.com/mcp";
          oauth = false;
          headers.CONTEXT7_API_KEY = "{file:${config.sops.secrets.context7_api_key.path}}";
        };
        nixos = {
          type = "local";
          command = [
            "${lib.getExe pkgs.mcp-nixos}"
            "--"
          ];
        };
        gh_grep = {
          type = "remote";
          url = "https://mcp.grep.app";
        };
        grafana = {
          type = "local";
          command = [
            "${lib.getExe pkgs.mcp-grafana}"
          ];
          environment = {
            GRAFANA_URL = "https://grafana.home.hyshka.com/";
            GRAFANA_SERVICE_ACCOUNT_TOKEN = "{file:${config.sops.secrets.grafana_service_account_token.path}}";
          };
        };
      };
    };
  };
}
