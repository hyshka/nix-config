{ config, lib, ... }:
let
  privateRoot = "/var/lib/private";
  persistRoot = "/persist";
  persistedDirectories =
    map (entry: entry.directory)
      config.environment.persistence."${persistRoot}".directories;
  persistsPrivate = lib.any (
    directory: directory == privateRoot || lib.hasPrefix "${privateRoot}/" directory
  ) persistedDirectories;
in
lib.mkIf persistsPrivate {
  systemd.tmpfiles.rules = [
    "d ${persistRoot}${privateRoot} 0700 root root -"
    "d ${privateRoot} 0700 root root -"
  ];
}
