{ config, pkgs, ... }:
let
  textfileDir = "/var/lib/prometheus-node-exporter-text-files";
in
{
  system.activationScripts.node-exporter-system-version.text = ''
    ${pkgs.coreutils}/bin/install -d -m 0775 ${textfileDir}
    printf 'system_version_info{version="%s"} 1\n' '${config.system.nixos.label}' > ${textfileDir}/system-version.prom.next
    ${pkgs.coreutils}/bin/mv ${textfileDir}/system-version.prom.next ${textfileDir}/system-version.prom
  '';
}
