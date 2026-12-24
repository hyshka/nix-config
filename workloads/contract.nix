{
  isClosure = workload: workload.runtime != "oci";

  activationOf = workload: if workload.runtime == "oci" then "tofu" else "closure";

  nixosKind = runtime: if runtime == "nixos-vm" then "virtual-machine" else "container";
}
