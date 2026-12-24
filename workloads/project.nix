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
      workloads ? { },
    }:
    let
      portDeclarations = lib.mapAttrsToList (_: workload: {
        remote = workload.remote or "tiny1";
        ports = workload.ports or [ ];
      }) workloads;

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
      workloads ? { },
    }:
    lib.mapAttrs (name: workload: {
      remote = workload.remote or "tiny1";
      project = workload.project or "lab-default";
      routes = lib.mapAttrs (label: route: {
        host = "${label}.home.hyshka.com";
        upstream = "http://${name}.incus:${toString route.port}";
      }) (workload.routes or { });
      activation = contract.activationOf workload;
    }) workloads;
in
{
  inherit
    workloadMetadata
    exposedPorts
    upgradeTiers
    ;
}
