{ workloads }:
let
  platform = import ../platform.nix;
  names = builtins.attrNames workloads;
  held = name: workloads.${name}.hold or false;
  critical = name: workloads.${name}.critical or false;
  tierOf =
    name:
    if held name then
      "hold"
    else if critical name then
      "critical"
    else
      "default";
in
builtins.listToAttrs (
  map (tier: {
    name = tier;
    value = builtins.filter (name: tierOf name == tier) names;
  }) platform.tiers
)
