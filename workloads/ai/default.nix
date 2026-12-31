{
  workloads.ai = {
    runtime = "nixos-container";
    remote = "starship";
    project = "lab-ai";
    profile = "nixos-container";
    nixos.configuration = ./configuration.nix;
    routes.ollama.port = 11434;
  };

  resource.incus_instance.ai = {
    depends_on = [ "incus_storage_volume.ai-persist" ];
    device = [
      {
        name = "persist";
        type = "disk";
        properties = {
          pool = "default";
          source = "ai-persist";
          path = "/persist";
        };
      }
      {
        name = "gpu";
        type = "gpu";
        properties = {
          pci = "0000:2b:00.0";
          gid = "303";
        };
      }
      {
        name = "kfd";
        type = "unix-char";
        properties = {
          source = "/dev/kfd";
          path = "/dev/kfd";
          gid = "303";
        };
      }
    ];
  };

  resource.incus_storage_volume."ai-persist" = {
    remote = "starship";
    name = "ai-persist";
    pool = "default";
    project = "lab-ai";
    config."security.shifted" = "true";
    lifecycle.prevent_destroy = true;
  };
}
