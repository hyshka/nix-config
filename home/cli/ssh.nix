{
  lib,
  hostRegistry,
  ...
}:
let
  hosts = lib.mapAttrs' (
    name: _:
    lib.nameValuePair "Host ${name}" {
      host = name;
      hostname = name;
      user = "hyshka";
    }
  ) hostRegistry;
in
{
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings = {
      # Sane defaults
      "Host *" = {
        forwardAgent = false;
        addKeysToAgent = "no";
        compression = false;
        serverAliveInterval = 0;
        serverAliveCountMax = 3;
        hashKnownHosts = false;
        userKnownHostsFile = "~/.ssh/known_hosts";
        controlMaster = "no";
        controlPath = "~/.ssh/master-%r@%n:%p";
        controlPersist = "no";
      };
      # Force gpg-agent to open in current terminal
      # https://wiki.archlinux.org/title/GnuPG#Configure_pinentry_to_use_the_correct_TTY
      "Match host * exec 'gpg-connect-agent UPDATESTARTUPTTY /bye'" = { };
    }
    // hosts;
  };
}
