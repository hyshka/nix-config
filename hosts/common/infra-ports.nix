{
  config,
  lib,
  infra,
  ...
}:
let
  hostPorts = infra.exposedPorts.${config.networking.hostName} or { };
  portsFor = protocol: hostPorts.${protocol} or [ ];
  globalPorts = protocol: map (p: p.port) (lib.filter (p: p.interfaces == [ ]) (portsFor protocol));
  scopedPorts =
    lib.concatMap
      (
        protocol:
        map (p: p // { inherit protocol; }) (lib.filter (p: p.interfaces != [ ]) (portsFor protocol))
      )
      [
        "tcp"
        "udp"
      ];
  interfaces = lib.foldl' (
    acc: p:
    lib.foldl' (
      acc: name:
      let
        interface =
          acc.${name} or {
            tcp = [ ];
            udp = [ ];
          };
      in
      acc
      // {
        ${name} = interface // {
          ${p.protocol} = interface.${p.protocol} ++ [ p.port ];
        };
      }
    ) acc p.interfaces
  ) { } scopedPorts;
in
{
  networking.firewall.allowedTCPPorts = globalPorts "tcp";
  networking.firewall.allowedUDPPorts = globalPorts "udp";
  networking.firewall.interfaces = lib.mapAttrs (_: ports: {
    allowedTCPPorts = ports.tcp;
    allowedUDPPorts = ports.udp;
  }) interfaces;
}
