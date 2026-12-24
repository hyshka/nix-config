{ lib }:
let
  upgradeTiers =
    {
      nixosImages ? { },
    }:
    import ./upgrade-tiers.nix {
      workloads = lib.mapAttrs (_: c: {
        inherit (c) critical hold;
      }) nixosImages;
    };

  exposedPorts =
    {
      instances ? { },
      nixosImages ? { },
      workloadPorts ? { },
    }:
    let
      portDeclarations =
        lib.mapAttrsToList (_: c: {
          inherit (c) remote ports;
        }) nixosImages
        ++ lib.mapAttrsToList (name: ports: {
          remote = (instances.${name} or { }).remote or "tiny1";
          inherit ports;
        }) workloadPorts;

      exposedPorts = lib.foldl' (
        acc: declaration:
        lib.foldl' (
          acc: p:
          let
            remote =
              acc.${declaration.remote} or {
                tcp = [ ];
                udp = [ ];
              };
          in
          acc
          // {
            ${declaration.remote} = remote // {
              ${p.protocol} = remote.${p.protocol} ++ [
                {
                  inherit (p) port interfaces;
                }
              ];
            };
          }
        ) acc declaration.ports
      ) { } portDeclarations;
    in
    exposedPorts;

  workloadMetadata =
    {
      instances ? { },
      workloadRoutes ? { },
    }:
    let
      workloadMetadata = lib.mapAttrs (name: instance: {
        inherit (instance) remote project;
        routes = lib.mapAttrs (label: route: {
          host = "${label}.home.hyshka.com";
          upstream = "http://${name}.incus:${toString route.port}";
        }) (workloadRoutes.${name} or { });
      }) instances;
    in
    workloadMetadata;
in
{
  inherit
    workloadMetadata
    exposedPorts
    upgradeTiers
    ;
}
