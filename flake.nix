{
  description = "Declarative system configuration using nix";

  nixConfig = {
    extra-substituters = [
      "https://nix-community.cachix.org"
      "https://mic92.cachix.org"
      "https://catppuccin.cachix.org"
      "https://cache.numtide.com"
    ];
    extra-trusted-public-keys = [
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "mic92.cachix.org-1:gi8IhgiT3CYZnJsaW7fxznzTkMUOn1RY4GmXdT/nXYQ="
      "catppuccin.cachix.org-1:noG/4HkbhJb+lUAdKrph6LaozJvAeEEZj4N732IysmU="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
    ];
  };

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

    openchamber-nix = {
      url = "github:x13-me/openchamber-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # OpenChamber v2 package source. x13-me/openchamber-nix (which provides the
    # NixOS module) is still pinned to OpenChamber 1.24.2, which only supports
    # OpenCode 1.x. This flake packages the official @openchamber/web 2.x npm
    # release, which runs on OpenCode 2.
    openchamber-pkg = {
      url = "github:Tarow/openchamber-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zimfw = {
      url = "github:joedevivo/zimfw.nix";
      inputs.home-manager.follows = "home-manager";
    };

    unocss-language-server = {
      url = "github:xna00/unocss-language-server";
      # Do not follow nixpkgs to avoid pnpmDeps hash mis-match in the unocss-language-server nix pkg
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
      treefmtEval = forEachSystem (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        (treefmt-nix.lib.evalModule pkgs ./treefmt.nix)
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
                # Explicity add unfree packages for home-manager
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
            system = system;
            config = nixpkgsConfig;
          };
        in
        home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          extraSpecialArgs = { inherit inputs outputs; };
          modules = [ ./home/${username}/${hostname}.nix ];
        };

      pkgs = nixpkgs.legacyPackages."x86_64-linux";
      tofu = pkgs.opentofu;
      terraformConfiguration = terranix.lib.terranixConfiguration {
        system = "x86_64-linux";
        modules = [ ./infra/config.nix ];
        extraArgs = { inherit inputs lib; };
      };

      infra = terraformConfiguration.passthru._meta;
      imageArtifacts = infra.imageArtifacts;

      imageVarsFile = pkgs.writeText "image-vars.json" (
        builtins.toJSON {
          image_files = lib.mapAttrs (_name: a: {
            inherit (a) data_path metadata_path;
          }) imageArtifacts;
        }
      );

      imageRootsFile = pkgs.writeText "image-roots.tsv" (
        lib.concatStringsSep "\n" (
          lib.concatLists (
            lib.mapAttrsToList (name: a: [
              "${name}\timage\t${a.image}"
              "${name}\tmetadata\t${a.metadata}"
              "${name}\ttoplevel\t${a.toplevel}"
            ]) imageArtifacts
          )
        )
        + "\n"
      );

      # One root per artifact, replaced in place. A path stays only while a link
      # reaches it; links for images that no longer exist are pruned here.
      imageRootsScript =
        pkgs:
        {
          onLocked ? "exit 0",
        }:
        ''
          rootsDir="''${NIX_GC_ROOTS_DIR:-/var/lib/nix-gc-roots/images}"
          if mkdir -p "$rootsDir" 2>/dev/null && [ -w "$rootsDir" ]; then
            if [ ! -e "$rootsDir/.lock" ]; then
              ( umask 0002; : > "$rootsDir/.lock" )
            fi
            chmod g+w "$rootsDir/.lock" 2>/dev/null || true
            exec 9>>"$rootsDir/.lock"
            if ! ${pkgs.util-linux}/bin/flock -n 9; then
              echo "another image-roots run holds $rootsDir/.lock" >&2
              ${onLocked}
            fi
            declare -A expected=()
            while IFS=$'\t' read -r name artifact path; do
              [ -n "$name" ] || continue
              expected["$name-$artifact"]=1
              ${pkgs.nix}/bin/nix-store --add-root "$rootsDir/$name-$artifact" --indirect -r "$path"
            done < ${imageRootsFile}
            for link in "$rootsDir"/*; do
              [ -L "$link" ] || continue
              base="''${link##*/}"
              if [ -z "''${expected[$base]:-}" ]; then
                rm -f "$link"
              fi
            done
          else
            echo "skipping image GC roots: $rootsDir is not writable" >&2
          fi
        '';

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
          extraArgs =
            {
              plan = [ "-lock-timeout=5m" ];
              apply = [
                "-auto-approve"
                "-lock-timeout=5m"
                "-parallelism=3"
              ];
              destroy = [ "-lock-timeout=5m" ];
              validate = [ ];
            }
            .${cmd} or [ ];
          varArgs = lib.optionalString (varFile != null) "-var-file=${varFile}";
        in
        {
          type = "app";
          meta.description = description;
          program = toString (
            pkgs.writers.writeBash name ''
              set -euo pipefail

              ${lib.optionalString rootImages (imageRootsScript pkgs { onLocked = "exit 1"; })}

              if [ -n "''${CI:-}" ]; then
                # CI: keep checkout clean and never rewrite the lock file.
                workdir="$(mktemp -d)"
                trap 'rm -rf "$workdir"' EXIT
                ln -sf ${terraformConfiguration} "$workdir/config.tf.json"
                cp -f ./.terraform.lock.hcl "$workdir/" 2>/dev/null || true
                cd "$workdir"
                initArgs=(-input=false -lockfile=readonly)
              else
                ln -sf ${terraformConfiguration} config.tf.json
                initArgs=()
              fi

              if [ -n "''${TOFU_INIT_ARGS:-}" ]; then
                # shellcheck disable=SC2206
                initArgs+=(''${TOFU_INIT_ARGS})
              fi

              if [ ${cmd} = validate ]; then
                ${tofu}/bin/tofu init -backend=false "''${initArgs[@]}"
                ${tofu}/bin/tofu validate "$@"
                exit
              fi

              ${tofu}/bin/tofu init "''${initArgs[@]}"
              ${tofu}/bin/tofu ${cmd} ${lib.escapeShellArgs extraArgs} ${varArgs} "$@"
            ''
          );
        };
    in
    {
      inherit lib;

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
            opentofu
            prek
            treefmtEval.${system}.config.build.wrapper
          ];
        };
      });

      formatter = forEachSystem (system: treefmtEval.${system}.config.build.wrapper);
      checks = forEachSystem (system: {
        formatting = treefmtEval.${system}.config.build.check self;
        eval = nixpkgs.legacyPackages.${system}.writeText "eval-ok" (
          lib.concatStringsSep "\n" (
            map (
              h:
              builtins.unsafeDiscardStringContext
                self.nixosConfigurations.${h}.config.system.build.toplevel.drvPath
            ) (builtins.attrNames self.nixosConfigurations)
            ++ map (
              h: builtins.unsafeDiscardStringContext self.homeConfigurations.${h}.activationPackage.drvPath
            ) (builtins.attrNames self.homeConfigurations)
          )
        );
      });

      # NixOS configuration entrypoint
      # nh os built/boot/switch
      nixosConfigurations = {
        starship = lib.nixosSystem {
          modules = [ ./hosts/nixos/starship ];
          specialArgs = { inherit inputs outputs infra; };
        };
        scadrial = lib.nixosSystem {
          modules = [ ./hosts/nixos/scadrial ];
          specialArgs = { inherit inputs outputs infra; };
        };
        tiny1 = lib.nixosSystem {
          modules = [ ./hosts/nixos/tiny1 ];
          specialArgs = { inherit inputs outputs infra; };
        };
        ashyn = lib.nixosSystem {
          modules = [ ./hosts/nixos/ashyn ];
          specialArgs = { inherit inputs outputs infra; };
        };
      };

      # Standalone home-manager configurations
      # nh home build/switch
      homeConfigurations = {
        "hyshka@starship" = mkHome {
          system = "x86_64-linux";
          hostname = "starship";
        };
        "hyshka@ashyn" = mkHome {
          system = "x86_64-linux";
          hostname = "ashyn";
        };
      };

      apps = nixpkgs.lib.genAttrs [ "x86_64-linux" ] (system: {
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
          program = toString (
            nixpkgs.legacyPackages.${system}.writers.writeBash "image-roots" ''
              set -euo pipefail

              ${imageRootsScript nixpkgs.legacyPackages.${system} { }}
            ''
          );
        };
        lint = {
          type = "app";
          meta.description = "Run prek over all tracked files";
          program = toString (
            nixpkgs.legacyPackages.${system}.writers.writeBash "lint" ''
              exec ${nixpkgs.legacyPackages.${system}.prek}/bin/prek run --all-files "$@"
            ''
          );
        };
        install-hooks = {
          type = "app";
          meta.description = "Install the prek git hooks";
          program = toString (
            nixpkgs.legacyPackages.${system}.writers.writeBash "install-hooks" ''
              exec ${nixpkgs.legacyPackages.${system}.prek}/bin/prek install --allow-missing-config "$@"
            ''
          );
        };
      });
    };
}
