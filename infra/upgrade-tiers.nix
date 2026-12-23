{ workloads }:
let
  names = builtins.attrNames workloads;
  held = name: workloads.${name}.hold or false;
  critical = name: workloads.${name}.critical or false;
in
{
  default = builtins.filter (name: !critical name && !held name) names;
  critical = builtins.filter (name: critical name && !held name) names;
}
