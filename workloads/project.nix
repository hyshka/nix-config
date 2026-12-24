{ lib }:
let
  contract = import ./contract.nix;

  upgradeTiers =
    {
      workloads ? { },
    }:
    import ./upgrade-tiers.nix {
      workloads = lib.filterAttrs (_: workload: contract.isClosure workload) workloads;
    };

  exposedPorts =
    {
      instances ? { },
      workloads ? { },
      workloadPorts ? { },
    }:
    let
      portDeclarations =
        lib.mapAttrsToList (_: workload: {
          remote = workload.remote or "tiny1";
          ports = workload.ports or [ ];
        }) workloads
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
      workloads ? { },
      workloadRoutes ? { },
    }:
    let
      routesOf =
        name: workload:
        lib.mapAttrs (label: route: {
          host = "${label}.home.hyshka.com";
          upstream = "http://${name}.incus:${toString route.port}";
        }) (if workload == null then workloadRoutes.${name} or { } else workload.routes or { });

      workloadMetadata = lib.mapAttrs (
        name: instance:
        let
          workload = workloads.${name} or null;
        in
        if workload == null then
          {
            inherit (instance) remote project;
            routes = routesOf name null;
            activation = "tofu";
          }
        else
          {
            remote = workload.remote or "tiny1";
            project = workload.project or "lab-default";
            routes = routesOf name workload;
            activation = contract.activationOf workload;
          }
      ) instances;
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
