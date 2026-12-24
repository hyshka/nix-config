{
  workloads.byparr = {
    runtime = "oci";
    remote = "tiny1";
    project = "lab-default";
    oci = {
      image = "oci-github:thephaseless/byparr:3.1.1@sha256:c66fa161187b8fa527bfad7eefa2647ea1c553f77df68cbffd6fe83366d1787b";
      type = "container";
    };
  };
}
