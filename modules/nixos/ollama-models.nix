{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.ollama;

  modelType = lib.types.submodule {
    options = {
      from = lib.mkOption {
        type = lib.types.str;
        description = "Base model or path the Modelfile starts FROM.";
      };
      parameters = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.oneOf [
            lib.types.str
            lib.types.int
            lib.types.float
          ]
        );
        default = { };
        description = "Runtime parameters, rendered as PARAMETER lines in sorted key order.";
      };
      system = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "System prompt, rendered as a SYSTEM line.";
      };
      template = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Prompt template, rendered as a TEMPLATE line.";
      };
      adapter = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "LoRA adapter path, rendered as an ADAPTER line.";
      };
    };
  };

  models = cfg.modelConfigs;
  modelNames = lib.attrNames models;
  baseModels = lib.sort builtins.lessThan (
    lib.unique (map (model: model.from) (lib.attrValues models))
  );

  ollama = lib.getExe cfg.package;

  quote = value: ''"${builtins.replaceStrings [ "\\" ''"'' ] [ "\\\\" "\\\"" ] value}"'';

  renderValue =
    value:
    if builtins.isString value then
      (if builtins.match "[A-Za-z0-9._:/-]+" value != null then value else quote value)
    else if builtins.isFloat value then
      builtins.toJSON value
    else
      toString value;

  renderModel =
    name: model:
    pkgs.writeText "ollama-modelfile-${lib.replaceStrings [ ":" "/" ] [ "-" "_" ] name}" (
      lib.concatStringsSep "\n" (
        [ "FROM ${model.from}" ]
        ++ map (key: "PARAMETER ${key} ${renderValue model.parameters.${key}}") (
          lib.attrNames model.parameters
        )
        ++ lib.optional (model.system != null) ''SYSTEM """${model.system}"""''
        ++ lib.optional (model.template != null) ''TEMPLATE """${model.template}"""''
        ++ lib.optional (model.adapter != null) "ADAPTER ${model.adapter}"
      )
      + "\n"
    );

  modelfiles = lib.mapAttrs renderModel models;

  script = ''
    set -eu

    wait_for_server() {
      attempts=0
      until ${ollama} list >/dev/null 2>&1; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge 60 ]; then
          echo "ollama: server did not answer within 120s" >&2
          exit 1
        fi
        ${pkgs.coreutils}/bin/sleep 2
      done
    }

    pull_if_missing() {
      if printf '%s\n' "$installed" | ${pkgs.gnugrep}/bin/grep -qxF -- "$1"; then
        echo "ollama: $1 is already present"
      else
        echo "ollama: pulling $1"
        ${ollama} pull "$1"
      fi
    }

    wait_for_server
    installed="$(${ollama} list | ${pkgs.gawk}/bin/awk 'NR > 1 { print $1 }')"

  ''
  + lib.concatMapStrings (model: "pull_if_missing ${lib.escapeShellArg model}\n") baseModels
  + lib.concatMapStrings (name: ''
    ${ollama} rm ${lib.escapeShellArg name} >/dev/null 2>&1 || true
    ${ollama} create ${lib.escapeShellArg name} -f ${lib.escapeShellArg "${modelfiles.${name}}"}
  '') modelNames;
in
{
  options.services.ollama.modelConfigs = lib.mkOption {
    type = lib.types.attrsOf modelType;
    default = { };
    example = {
      "gemma4:12b-32k-lab" = {
        from = "gemma4:12b";
        parameters.num_ctx = 32768;
      };
    };
    description = ''
      Custom models, keyed by the model name to create. Each entry is rendered to
      a Modelfile in the Nix store as `FROM`, the `PARAMETER` lines in sorted key
      order, then `SYSTEM`, `TEMPLATE` and `ADAPTER` when set, and created by
      `ollama-custom-models.service` after the declared models are loaded.

      The unit talks to `127.0.0.1:<services.ollama.port>`, so
      `services.ollama.host` must stay loopback or a wildcard address.
    '';
  };

  config = {
    assertions = [
      {
        assertion = lib.all (name: !builtins.elem name cfg.loadModels) modelNames;
        message = ''
          services.ollama.modelConfigs declares custom model names that also
          appear in services.ollama.loadModels:
          ${lib.concatStringsSep ", " (builtins.filter (name: builtins.elem name cfg.loadModels) modelNames)}.
          ollama-model-loader runs ollama pull for every loadModels entry
          unconditionally, and a custom tag is not in the ollama registry, so
          the pull fails and the loader retries forever.
        '';
      }
      {
        assertion =
          !cfg.syncModels
          || lib.all (name: lib.any (declared: lib.hasPrefix declared name) cfg.loadModels) modelNames;
        message = ''
          services.ollama.syncModels removes installed models that match no
          services.ollama.loadModels name, and these custom models do not start
          with one:
          ${
            lib.concatStringsSep ", " (
              builtins.filter (name: !(lib.any (declared: lib.hasPrefix declared name) cfg.loadModels)) modelNames
            )
          }.
          Disable syncModels or make every custom name start with a declared
          name, otherwise ollama-model-loader removes the model and this unit
          recreates it on every start.
        '';
      }
    ];

    systemd.services.ollama-custom-models = lib.mkIf (cfg.enable && models != { }) {
      description = "Create custom ollama models from declarative Modelfiles";
      wantedBy = [ "multi-user.target" ];
      requires = [ "ollama.service" ];
      wants = [
        "ollama-model-loader.service"
        "network-online.target"
      ];
      after = [
        "ollama.service"
        "ollama-model-loader.service"
        "network-online.target"
      ];
      startLimitBurst = 10;
      startLimitIntervalSec = 3600;
      environment = {
        HOME = "/tmp";
        OLLAMA_HOST = "127.0.0.1:${toString cfg.port}";
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "30s";
        DynamicUser = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        NoNewPrivileges = true;
        UMask = "0077";
        CapabilityBoundingSet = [ "" ];
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
      };
      script = script;
    };
  };
}
