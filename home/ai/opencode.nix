{ inputs, pkgs, ... }:
{
  home.packages = [
    pkgs.wl-clipboard
    pkgs.mcp-nixos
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
            "mcp-nixos"
            "--"
          ];
          enabled = true;
        };
        gh_grep = {
          type = "remote";
          url = "https://mcp.grep.app";
          enabled = true;
        };
      };
    };
  };
}
