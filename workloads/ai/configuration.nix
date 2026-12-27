{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ../../modules/nixos/ollama-models.nix ];

  environment.systemPackages = with pkgs; [
    radeontop
    rocmPackages.rocminfo
  ];

  services.ollama = {
    enable = true;
    openFirewall = true;
    syncModels = true;
    host = "0.0.0.0";
    loadModels = [
      "gemma4:12b-it-qat"
      "mimo-v2.6:9b"
      "qwen3.5:2b"
    ];
    modelConfigs = {
      "gemma4:12b-it-qat-32k" = {
        from = "gemma4:12b-it-qat";
        parameters = {
          num_ctx = 32768;
        };
      };
      "gemma4:12b-it-qat-128k" = {
        from = "gemma4:12b-it-qat";
        parameters = {
          num_ctx = 131072;
        };
      };
      "gemma4:12b-it-qat-256k" = {
        from = "gemma4:12b-it-qat";
        parameters = {
          num_ctx = 262144;
        };
      };
      "mimo-v2.6:9b-128k-coding" = {
        from = "mimo-v2.6:9b";
        parameters = {
          num_ctx = 131072;
        };
      };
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
      OLLAMA_KV_CACHE_TYPE = "q8_0";
      OLLAMA_KEEP_ALIVE = "10m";
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_MAX_LOADED_MODELS = "2";
    };
  };

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/private/ollama"
    ];
  };

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet ollama || fail "ollama is not active"
    ${config.systemd.package}/bin/systemctl is-active --quiet ollama-custom-models || fail "ollama-custom-models is not active"
    test -c /dev/kfd || fail "/dev/kfd is missing"
    test -d /dev/dri || fail "/dev/dri is missing"
    response="$(${lib.getExe pkgs.curl} --noproxy '*' --fail --silent --show-error --max-time 2 http://127.0.0.1:11434/api/tags)" || fail "ollama API request failed"
    ${lib.concatStringsSep "\n" (
      map
        (
          name:
          "${pkgs.jq}/bin/jq -e --arg name ${lib.escapeShellArg name} '.models[] | select(.name == $name or .model == $name)' <<< \"$response\" > /dev/null || fail \"model ${name} is not available\""
        )
        (
          lib.unique (config.services.ollama.loadModels ++ lib.attrNames config.services.ollama.modelConfigs)
        )
    )}
  '';
}
