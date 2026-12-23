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
      url = "github:Mic92/niks3";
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
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    catppuccin = {
      url = "github:catppuccin/nix";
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

    openchamber = {
      url = "github:openchamber/openchamber";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zimfw = {
      url = "github:joedevivo/zimfw.nix";
      inputs.home-manager.follows = "home-manager";
    };

    unocss-language-server = {
      url = "github:xna00/unocss-language-server";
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

      baseTargets = import ./infra/base-targets.nix;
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
        modules = [ ./infra/config.nix ];
        extraArgs = { inherit inputs lib; };
      };

      infra = terraformConfiguration.passthru._meta;

      incusConfigurations = lib.mapAttrs (
        _: u:
        u.system
        // {
          inherit (u)
            image
            metadata
            toplevel
            data_path
            metadata_path
            ;
        }
      ) infra.incusUnits;

      imageVarsFile = pkgs.writeText "image-vars.json" (
        builtins.toJSON {
          image_files = lib.mapAttrs (_name: c: {
            inherit (c) data_path metadata_path;
          }) incusConfigurations;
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

      imageRootsFile = pkgs.writeText "image-roots.tsv" (
        lib.concatStringsSep "\n" (
          lib.concatLists (
            lib.mapAttrsToList (name: c: [
              "${name}\timage\t${c.image}"
              "${name}\tmetadata\t${c.metadata}"
              "${name}\ttoplevel\t${c.toplevel}"
            ]) incusConfigurations
          )
        )
        + "\n"
      );

      # One root per artifact, replaced in place. A path stays only while a link
      # reaches it; links for images that no longer exist are pruned here.
      mkImageRoots =
        pkgs:
        pkgs.writeShellApplication {
          name = "image-roots";
          runtimeInputs = with pkgs; [
            coreutils
            nix
            util-linux
          ];
          text = ''
            IMAGE_ROOTS_FILE=${lib.escapeShellArg (toString imageRootsFile)}
            ${builtins.readFile ./scripts/image-roots.sh}
          '';
        };

      mkTofuApp =
        {
          pkgs,
          name,
          cmd,
          varFile ? null,
          rootImages ? false,
          description ? "Run OpenTofu ${cmd} against the Incus workload infrastructure",
        }:
        let
          app = pkgs.writeShellApplication {
            inherit name;
            runtimeInputs = with pkgs; [
              coreutils
              opentofu
            ];
            text = ''
              export TOFU_CONFIG=${lib.escapeShellArg (toString terraformConfiguration)}
              export TOFU_CMD=${lib.escapeShellArg cmd}
              unset TOFU_ROOT_IMAGES TOFU_VAR_FILE IMAGE_ROOTS
            ''
            + lib.optionalString (varFile != null) ''
              export TOFU_VAR_FILE=${lib.escapeShellArg (toString varFile)}
            ''
            + lib.optionalString rootImages ''
              export TOFU_ROOT_IMAGES=1
              export IMAGE_ROOTS=${lib.escapeShellArg "${mkImageRoots pkgs}/bin/image-roots"}
            ''
            + builtins.readFile ./scripts/tofu.sh;
          };
        in
        {
          type = "app";
          meta.description = description;
          program = "${app}/bin/${name}";
        };
    in
    {
      inherit lib;
      inherit incusConfigurations;
      inherit incusBaseImages;
      inherit incusBaseSmoke;
      inherit (infra) workloadMetadata incusBaseImageResources;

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
            git
            gnugrep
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
          workloadContainer = mkWorkloadBase ./infra/container.nix;
          workloadVirtualMachine = mkWorkloadBase ./infra/virtual-machine.nix;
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
              grep -Fx 'extra-substituters = http://tiny1.tail7dfc7.ts.net:5751' ${nixConf}
              grep -Fx 'extra-trusted-public-keys = nix-cache-1:7yLfCZE5Ne+JpeFrE0JbiqQsROI3wvutyhi2kB/927E=' ${nixConf}
              grep -Fx 'require-sigs = true' ${nixConf}
            '';
          checkWorkload =
            name: nixos:
            let
              c = nixos.config;
            in
            require name [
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
            text = builtins.readFile ./scripts/publish.sh;
          };
        in
        {
          plan = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "plan";
            cmd = "plan";
            varFile = imageVarsFile;
          };
          apply = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "apply";
            cmd = "apply";
            varFile = imageVarsFile;
            rootImages = true;
          };
          destroy = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "destroy";
            cmd = "destroy";
            varFile = imageVarsFile;
          };
          validate = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "validate";
            cmd = "validate";
          };
          force-unlock = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "force-unlock";
            cmd = "force-unlock";
          };
          import = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "import";
            cmd = "import";
            varFile = imageVarsFile;
          };
          default = mkTofuApp {
            pkgs = nixpkgs.legacyPackages.${system};
            name = "plan";
            cmd = "plan";
            varFile = imageVarsFile;
            description = "Alias for the plan app";
          };
          image-roots = {
            type = "app";
            meta.description = "Create or prune the image GC roots for the next apply";
            program = "${mkImageRoots nixpkgs.legacyPackages.${system}}/bin/image-roots";
          };
          cache-pins = {
            type = "app";
            meta.description = "Rotate closure cache retention pins";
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
            program = "${
              pkgs.writeShellApplication {
                name = "upgrade";
                runtimeInputs = with pkgs; [
                  bash
                  coreutils
                  incus
                  jq
                  nix
                ];
                text = builtins.readFile ./scripts/upgrade.sh;
              }
            }/bin/upgrade";
          };
          eval = {
            type = "app";
            meta.description = "Evaluate every host, home, and image unit";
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
