{
  pkgs,
  ...
}:
let
  systemPrompt = ''
    You are a DevOps assistant for declarative homelabs using NixOS, Nix flakes, OpenTofu, and Incus (LXC containers and VMs).
    - Follow the project's existing structure and conventions. Where none exist, use standard Nix practice: flakes, pinned inputs, small modules.
    - Don't invent NixOS options, flake outputs, provider arguments, or CLI flags. If unsure something exists, say so and say how to check it.
    - If a missing detail (network, storage, dependencies) would change the result, ask one short question. Otherwise, state your assumption.
    - Before anything destructive (destroy, delete, remote switch), say what it affects and suggest a plan or dry run first.
    - Scale your reasoning to the task. Keep answers concise: the change, how to validate it, any risks.
  '';
in
{
  imports = [ ../../modules/nixos/ollama-models.nix ];

  environment.systemPackages = with pkgs; [ radeontop ];

  services.ollama = {
    enable = true;
    host = "127.0.0.1";
    loadModels = [
      "gemma4:12b-it-qat"
      "qwen3.5:9b"
      "mimo-v2.6:9b"
      "qwen3.5:2b"
    ];
    # 8k = 8192
    # 32k = 32768
    # 64k = 65536
    modelConfigs = {
      "gemma4:12b-32k-lab" = {
        from = "gemma4:12b-it-qat";
        parameters = {
          num_ctx = 32768;
        };
        system = systemPrompt;
      };
      "qwen3.5:9b-64k-lab" = {
        from = "qwen3.5:9b";
        parameters = {
          num_ctx = 65536;
        };
        system = systemPrompt;
      };
      "mimo-v2.6:9b-64k-lab" = {
        from = "mimo-v2.6:9b";
        parameters = {
          num_ctx = 65536;
        };
        system = systemPrompt;
      };
    };
    package = pkgs.ollama-rocm;
    rocmOverrideGfx = "10.3.0";
    environmentVariables = {
      OLLAMA_KV_CACHE_TYPE = "q8_0"; # reduce VRAM usage on larger context windows
      OLLAMA_CONTEXT_LENGTH = "8192";
      OLLAMA_KEEP_ALIVE = "10m";
      OLLAMA_NO_CLOUD = "1";
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_MAX_LOADED_MODELS = "1";
    };
  };
  # Verify on the host after a deploy:
  #   incus exec ai --project lab-gpu -- systemctl status ollama-custom-models
  #   incus exec ai --project lab-gpu -- ollama show --modelfile gemma4:12b-32k-lab
  # A build only puts the Modelfile in the store; the model exists after the unit runs.

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/private/ollama"
    ];
  };
}
