{
  description = "Declarative system configuration using nix";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    niks3 = {
      url = "github:Mic92/niks3/v1.20.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixGL = {
      url = "github:nix-community/nixgl";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      # Nixvim recommends against using inputs.nixpkgs.follows = "nixpkgs"; as they test Nixvim against their own Nixpkgs revision. When encountering issues, removing follows should be one of the first debugging steps.
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko/v1.13.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix/v26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    superpowers = {
      url = "github:obra/superpowers/v7.1.0";
      flake = false;
    };

    ponytail = {
      url = "github:DietrichGebert/ponytail/v5.4.0";
      flake = false;
    };

    openchamber = {
      url = "github:openchamber/openchamber/v2.12.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zimfw = {
      url = "github:joedevivo/zimfw.nix";
      inputs.home-manager.follows = "home-manager";
    };

    unocss-language-server = {
      url = "github:xna00/unocss-language-server/v0.1.9";
      # Do not follow nixpkgs to avoid pnpmDeps hash mismatch in the unocss-language-server nix pkg
      #inputs.nixpkgs.follows = "nixpkgs";
    };

    hardware = {
      url = "github:nixos/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    terranix = {
      url = "github:terranix/terranix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      treefmt-nix,
      terranix,
      ...
    }@inputs:
    let
      inherit (self) outputs;
      lib = nixpkgs.lib // home-manager.lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forEachSystem = nixpkgs.lib.genAttrs systems;
      hostRegistry = import ./hosts/registry.nix;
      platform = import ./platform.nix;

      inherit (platform) baseTargets;
      baseMatrix = lib.unique (
        map (target: {
          system = hostRegistry.${target.remote}.system;
          inherit (target) kind;
        }) baseTargets
      );
      imageArtifact = import ./modules/nixos/incus-base/image-artifact.nix;
      mkIncusBase =
        system: kind: extraModules:
        lib.nixosSystem {
          inherit system;
          modules = [ ./modules/nixos/incus-base/${kind}.nix ] ++ extraModules;
        };
      foldBaseMatrix =
        build:
        lib.foldl' (
          acc: spec:
          acc
          // {
            ${spec.system} = (acc.${spec.system} or { }) // {
              ${spec.kind} = build spec;
            };
          }
        ) { } baseMatrix;
      incusBaseImages = foldBaseMatrix (
        spec:
        let
          nixos = mkIncusBase spec.system spec.kind [ ./modules/nixos/incus-base/image.nix ];
        in
        imageArtifact {
          inherit (spec) kind;
          inherit nixos;
        }
      );
      incusBaseSmoke = foldBaseMatrix (
        spec:
        (mkIncusBase spec.system spec.kind [
          {
            system.switch.enable = true;
            system.disableInstallerTools = true;
            system.tools.nixos-rebuild.enable = false;
            environment.etc."incus-base-smoke".text = "incus base smoke\n";
          }
        ]).config.system.build.toplevel
      );

      treefmtEval = forEachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        treefmt-nix.lib.evalModule pkgs ./treefmt.nix
      );

      # Helper to create standalone home-manager configurations
      mkHome =
        {
          system,
          hostname,
          username ? "hyshka",
          nixpkgsConfig ? {
            allowUnfreePredicate =
              pkg:
              builtins.elem (lib.getName pkg) [
                # Explicitly add unfree packages for home-manager
                "claude-code"
                "steam"
                "steam-unwrapped"
                "discord"
                "discord-unwrapped"
                "slack"
                "spotify"
              ];
          },
        }:
        let
          pkgs = import nixpkgs {
            inherit system;
            config = nixpkgsConfig;
          };
        in
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          extraSpecialArgs = { inherit inputs outputs hostRegistry; };
          modules = [ ./home/${username}/${hostname}.nix ];
        };

      pkgs = nixpkgs.legacyPackages."x86_64-linux";
      terraformConfiguration = terranix.lib.terranixConfiguration {
        system = "x86_64-linux";
        modules = [ ./workloads/config.nix ];
        extraArgs = { inherit inputs lib; };
      };
      cloudTerraformConfiguration = terranix.lib.terranixConfiguration {
        system = "x86_64-linux";
        modules = [ ./cloud/config.nix ];
        extraArgs = { inherit inputs lib; };
      };

      infra = terraformConfiguration.passthru._meta;

      incusConfigurations = lib.mapAttrs (
        _: u:
        u.system
        // {
          inherit (u) toplevel;
        }
      ) infra.incusUnits;

      tofuVarsFile = pkgs.writeText "tofu-vars.json" (
        builtins.toJSON {
          base_image_files = lib.listToAttrs (
            lib.concatLists (
              lib.mapAttrsToList (
                system: kinds:
                lib.mapAttrsToList (kind: c: {
                  name = "${system}/${kind}";
                  value = {
                    inherit (c) data_path metadata_path;
                  };
                }) kinds
              ) incusBaseImages
            )
          );
        }
      );

      tofuRoots = {
        workloads = {
          config = terraformConfiguration;
          varFile = tofuVarsFile;
          description = "OpenTofu root for Incus workloads (CI-managed)";
        };
        cloud = {
          config = cloudTerraformConfiguration;
          description = "OpenTofu root for cloud infrastructure (operator)";
        };
      };

      mkTofuApp =
        pkgs: name: root:
        let
          app = pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = with pkgs; [
              coreutils
              opentofu
            ];
            text = ''
              export TOFU_ROOT=${lib.escapeShellArg name}
              export TOFU_CONFIG=${lib.escapeShellArg (toString root.config)}
              unset TOFU_VAR_FILE
            ''
            + lib.optionalString ((root.varFile or null) != null) ''
              export TOFU_VAR_FILE=${lib.escapeShellArg (toString root.varFile)}
            ''
            + builtins.readFile ./scripts/tofu.sh;
          };
        in
        {
          type = "app";
          meta.description = root.description;
          program = "${app}/bin/${name}";
        };
    in
    {
      inherit lib;
      inherit incusConfigurations;
      inherit incusBaseImages;
      inherit incusBaseSmoke;
      inherit (infra) workloadMetadata incusBaseImageResources upgradeTiers;
      upgradeTierOrder = platform.tiers;

      # Reusable modules you might want to export
      # These are usually stuff you would upstream
      nixosModules = import ./modules/nixos;
      homeModules = import ./modules/home-manager;

      # Your custom packages and modifications, exported as overlays
      overlays = import ./overlays { inherit inputs; };

      # Your custom packages
      # Accessible through 'nix build', 'nix shell', etc
      packages = forEachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        import ./pkgs { inherit pkgs; }
      );

      # Dev shells
      devShells = forEachSystem (system: {
        default = import ./shell.nix { pkgs = nixpkgs.legacyPackages.${system}; };
        ci = nixpkgs.legacyPackages.${system}.mkShellNoCC {
          packages = with nixpkgs.legacyPackages.${system}; [
            bash
            coreutils
            diffutils
            findutils
            gawk
            git
            gnugrep
            gnused
            jq
            opentofu
            prek
            sops
            treefmtEval.${system}.config.build.wrapper
            yq-go
            commitizen
            betterleaks
            self.packages.${system}.uncomment
          ];
        };
      });

      formatter = forEachSystem (system: treefmtEval.${system}.config.build.wrapper);
      checks = forEachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          mkWorkloadBase =
            module:
            lib.nixosSystem {
              inherit system;
              modules = [ module ];
              specialArgs = { inherit inputs; };
            };
          container = mkIncusBase system "container" [ ./modules/nixos/incus-base/image.nix ];
          virtualMachine = mkIncusBase system "virtual-machine" [ ./modules/nixos/incus-base/image.nix ];
          workloadContainer = mkWorkloadBase ./workloads/container.nix;
          workloadVirtualMachine = mkWorkloadBase ./workloads/virtual-machine.nix;
          require =
            name: conditions:
            lib.concatMapStrings (item: if item.ok then "" else throw "${name}: ${item.message}") conditions;
          checkBase =
            name: nixos:
            let
              c = nixos.config;
              nixConf = c.environment.etc."nix/nix.conf".source;
            in
            require name [
              {
                ok = !c.services.openssh.enable;
                message = "sshd must be disabled";
              }
              {
                ok = !(c.fileSystems ? "/persist");
                message = "/persist must not be declared";
              }
              {
                ok = !(nixos.options ? sops);
                message = "sops must not be imported";
              }
              {
                ok = !(nixos.options.environment ? persistence);
                message = "impermanence must not be imported";
              }
            ]
            + ''
              # ${name}: Nix commands exist; switch and installer tools do not.
              test -x ${c.system.build.toplevel}/sw/bin/nix
              test -x ${c.system.build.toplevel}/sw/bin/nix-store
              test -x ${c.system.build.toplevel}/sw/bin/nix-env
              test ! -e ${c.system.build.toplevel}/bin/switch-to-configuration
              test ! -e ${c.system.build.toplevel}/sw/bin/nixos-rebuild
              test ! -e ${c.system.build.toplevel}/sw/bin/healthcheck
              grep -Fx 'extra-substituters = ${platform.cache.url}' ${nixConf}
              grep -Fx 'extra-trusted-public-keys = ${platform.cache.publicKey}' ${nixConf}
              grep -Fx 'require-sigs = true' ${nixConf}
            '';
          checkWorkload =
            name: nixos:
            let
              c = nixos.config;
            in
            require name [
              {
                ok = !c.services.openssh.enable;
                message = "sshd must be disabled";
              }
              {
                ok = c.nix.enable;
                message = "nix must be enabled";
              }
              {
                ok = c.system.switch.enable;
                message = "system switch must be enabled";
              }
              {
                ok = c.system.disableInstallerTools;
                message = "installer tools must be disabled";
              }
              {
                ok = !c.system.tools.nixos-rebuild.enable;
                message = "nixos-rebuild must be disabled";
              }
            ];
        in
        {
          formatting = treefmtEval.${system}.config.build.check self;
          incus-base = pkgs.runCommand "incus-base-check" { } ''
            set -euo pipefail
            ${checkBase "container" container}
            ${checkBase "virtual-machine" virtualMachine}
            ${checkWorkload "container workload" workloadContainer}
            ${checkWorkload "virtual-machine workload" workloadVirtualMachine}
            touch $out
          '';
          healthcheck-module = import ./tests/healthcheck-module.nix {
            inherit lib pkgs;
            module = ./modules/nixos/healthcheck.nix;
          };
          workload-logs = import ./tests/workload-logs.nix { inherit lib pkgs; };
          workload-persistence = import ./tests/workload-persistence.nix { inherit lib pkgs; };
          upgrade-tiers = import ./tests/upgrade-tiers.nix { inherit lib pkgs; };
          platform = import ./tests/platform.nix { inherit lib pkgs; };
          identity-allowlists = import ./tests/identity-allowlists.nix {
            inherit
              lib
              pkgs
              inputs
              terranix
              ;
          };
          workload-validation = import ./tests/workload-validation.nix {
            inherit
              lib
              pkgs
              inputs
              terranix
              ;
          };
        }
      );

      # NixOS configuration entrypoint
      # nh os built/boot/switch
      nixosConfigurations = lib.mapAttrs (
        name: host:
        lib.nixosSystem {
          modules = [
            { nixpkgs.hostPlatform = host.system; }
            ./hosts/nixos/${name}
          ];
          specialArgs = { inherit inputs outputs infra; };
        }
      ) hostRegistry;

      # Standalone home-manager configurations
      # nh home build/switch
      homeConfigurations = lib.mapAttrs' (
        name: host:
        lib.nameValuePair "hyshka@${name}" (mkHome {
          inherit (host) system;
          hostname = name;
        })
      ) (lib.filterAttrs (_: host: host.homeManager) hostRegistry);

      apps = nixpkgs.lib.genAttrs [ "x86_64-linux" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          cachePins = pkgs.writeShellApplication {
            name = "cache-pins";
            runtimeInputs = with pkgs; [
              bash
              coreutils
              jq
              niks3
            ];
            text = builtins.readFile ./scripts/cache-pins.sh;
          };
          publish = pkgs.writeShellApplication {
            name = "publish";
            runtimeInputs = with pkgs; [
              bash
              coreutils
              git
              jq
              nix
              nix-eval-jobs
              nix-fast-build
              niks3
              cachePins
            ];
            text = ''
              export NIKS3_SERVER_URL="''${NIKS3_SERVER_URL:-${platform.cache.url}}"
            ''
            + builtins.readFile ./scripts/publish.sh;
          };
          upgrade = pkgs.writeShellApplication {
            name = "upgrade";
            runtimeInputs = with pkgs; [
              bash
              coreutils
              incus
              jq
              nix
            ];
            text = builtins.readFile ./scripts/upgrade.sh;
          };
          upgradeTier = pkgs.writeShellApplication {
            name = "upgrade-tier";
            runtimeInputs = with pkgs; [
              bash
              coreutils
              nix
              upgrade
            ];
            text = builtins.readFile ./scripts/upgrade-tier.sh;
          };
          rootApps = lib.mapAttrs (name: root: mkTofuApp pkgs name root) tofuRoots;
        in
        rootApps
        // {
          default = rootApps.workloads;
          cache-pins = {
            type = "app";
            meta.description = "Rotate numbered workload retention pins";
            program = "${cachePins}/bin/cache-pins";
          };
          publish = {
            type = "app";
            meta.description = "Build and publish workload closures";
            program = "${publish}/bin/publish";
          };
          upgrade = {
            type = "app";
            meta.description = "Copy and switch a workload to its evaluated closure";
            program = "${upgrade}/bin/upgrade";
          };
          upgrade-tier = {
            type = "app";
            meta.description = "Run one workload activation tier in order, stopping at the first failure";
            program = "${upgradeTier}/bin/upgrade-tier";
          };
          eval = {
            type = "app";
            meta.description = "Evaluate every host, home, and workload unit";
            program = "${
              nixpkgs.legacyPackages.${system}.writeShellApplication {
                name = "eval";
                runtimeInputs = with nixpkgs.legacyPackages.${system}; [
                  nix
                ];
                text = builtins.readFile ./scripts/eval-units.sh;
              }
            }/bin/eval";
          };
          lint = {
            type = "app";
            meta.description = "Run prek over all tracked files";
            program = "${
              nixpkgs.legacyPackages.${system}.writeShellApplication {
                name = "lint";
                runtimeInputs = with nixpkgs.legacyPackages.${system}; [
                  bash
                  coreutils
                  findutils
                  git
                  gnugrep
                  jq
                  nix
                  prek
                  sops
                  yq-go
                  betterleaks
                  self.packages.${system}.uncomment
                ];
                text = ''
                  exec prek run --all-files "$@"
                '';
              }
            }/bin/lint";
          };
        }
      );
    };
}
