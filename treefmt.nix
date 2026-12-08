{
  projectRootFile = "flake.nix";
  # nix
  programs.deadnix.enable = true;
  programs.statix.enable = true;
  programs.nixfmt.enable = true;
  # markdown
  programs.rumdl-check.enable = true;
  programs.rumdl-format.enable = true;
  # bash
  programs.shellcheck.enable = true;
  programs.shfmt.enable = true;
  # data
  programs.yamlfmt.enable = true;
  programs.jsonfmt.enable = true;
  # spelling
  programs.typos = {
    enable = true;
    autoFix = false;
  };
  # After every fixer, so it sees the final text.
  settings.formatter.typos.priority = 4;
}
