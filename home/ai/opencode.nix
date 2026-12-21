{ inputs, pkgs, ... }:
{
  home.packages = [ pkgs.wl-clipboard ];

  programs.opencode = {
    enable = true;
    package = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode2;
    context = ./base.md;
    settings = {
      share = "disabled";
      autoupdate = false;
      model = "zen/claude-sonnet-4.6";
      small_model = "zen/claude-haiku-4.5";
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
            "nix"
            "run"
            "github:utensils/mcp-nixos"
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
    #"plugin-env" = {
    #  text = ''
    #    export const EnvProtection = async ({ project, client, $, directory, worktree }) => {
    #      return {
    #        "tool.execute.before": async (input, output) => {
    #          if (input.tool === "read" && output.args.filePath.includes(".env")) {
    #            throw new Error("Do not read .env files")
    #          }
    #        },
    #      }
    #    }
    #  '';
    #  target = "opencode/plugin/env-protection.js";
    #};
  };
}
