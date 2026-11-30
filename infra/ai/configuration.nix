{
  pkgs,
  ...
}:
{
  imports = [ ../../modules/nixos/ollama-models.nix ];

  environment.systemPackages = with pkgs; [ radeontop ];

  services.ollama = {
    enable = true;
    openFirewall = true;
    syncModels = true;
    host = "0.0.0.0";
    loadModels = [
      "gemma4:12b-it-qat"
      "qwen3.5:9b"
      "mimo-v2.6:9b"
      "qwen3.5:2b"
    ];
    # Common context windows
    # 8k = 8192
    # 32k = 32768
    # 64k = 65536
    modelConfigs = {
      # main everyday model
      "gemma4:12b-it-qat-32k" = {
        from = "gemma4:12b-it-qat";
        parameters = {
          num_ctx = 32768;
        };
      };
      "qwen3.5:9b-64k-coding" = {
        from = "qwen3.5:9b";
        parameters = {
          num_ctx = 65536;
        };
      };
      # main coding model
      "mimo-v2.6:9b-64k-coding" = {
        from = "mimo-v2.6:9b";
        parameters = {
          num_ctx = 65536;
        };
      };
      # small model for commit messages and labelling
      "qwen3.5:2b-nothink" = {
        from = "qwen3.5:2b";
        parameters = {
          num_ctx = 8192;
          num_predict = 64;
          temperature = 0.3;
        };
      };
    };
    package = pkgs.ollama-rocm;
    rocmOverrideGfx = "10.3.0";
    environmentVariables = {
      OLLAMA_NO_CLOUD = "1";
      OLLAMA_KV_CACHE_TYPE = "q8_0"; # reduce VRAM usage on larger context windows
      OLLAMA_CONTEXT_LENGTH = "8192";
      OLLAMA_KEEP_ALIVE = "10m";
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_MAX_LOADED_MODELS = "2";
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
