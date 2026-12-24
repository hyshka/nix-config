{ workloads }:
let
  platform = import ../platform.nix;
  names = builtins.attrNames workloads;

  declaredTiers =
    name:
    let
      declared = workloads.${name}.tier or null;
    in
    if declared == null then
      [ ]
    else if builtins.isList declared then
      declared
    else
      [ declared ];

  tierOf =
    name:
    let
      tiers = declaredTiers name;
    in
    if builtins.elem "hold" tiers then
      "hold"
    else if builtins.elem "critical" tiers then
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
