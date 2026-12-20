{
  inputs,
  lib,
  config,
  ...
}:
let
  system = "x86_64-linux";

  # Default project for every workload tofu owns. A workload with a device
  # passthrough overrides it via `nixosImages.<name>.project`. Hosts preseed the
  # projects alongside the restricted CI certificate (see
  # hosts/nixos/*/incus.nix), which keeps the CI credential away from anything in
  # `default`.
  defaultProject = "lab-default";

  hostRegistry = import ../hosts/registry.nix;
  incusRemotes = lib.filterAttrs (_: host: host.incusRemote != null) hostRegistry;

  folders = lib.attrNames (
    lib.filterAttrs (
      name: type: type == "directory" && builtins.pathExists (./. + "/${name}/default.nix")
    ) (builtins.readDir ./.)
  );

  baseModule = name: kind: {
    imports =
      lib.optional (kind == "container") ./container.nix
      ++ lib.optional (kind == "virtual-machine") ./virtual-machine.nix;
    networking.hostName = name;
  };

  build =
    name: c:
    lib.nixosSystem {
      inherit system;
      modules = [
        (baseModule name c.kind)
        c.configuration
        { nixpkgs.overlays = builtins.attrValues (import ../overlays { inherit inputs; }); }
      ];
      specialArgs = { inherit inputs; };
    };

  unixCharViolations =
    let
      propertiesOf =
        device:
        let
          raw = device.properties or null;
        in
        if builtins.isAttrs raw then raw else { };

      checkDevice =
        instanceName: device:
        let
          properties = propertiesOf device;
          effectiveSource = properties.source or properties.path or null;
          effectivePath = properties.path or properties.source or null;
          allowed =
            effectiveSource == "/dev/kfd"
            && effectivePath == "/dev/kfd"
            && !(properties ? major)
            && !(properties ? minor);
          deviceName = device.name or "<unnamed>";
        in
        lib.optional (!allowed)
          "lab-ai instance ${instanceName} unix-char device ${deviceName} must be /dev/kfd (source=${builtins.toJSON effectiveSource}, path=${builtins.toJSON effectivePath})";

      checkInstance =
        instanceName: instance:
        let
          devices = instance.device or null;
          deviceList = if builtins.isList devices then devices else [ ];
        in
        lib.concatMap (
          device:
          if builtins.isAttrs device && (device.type or null) == "unix-char" then
            checkDevice instanceName device
          else
            [ ]
        ) deviceList;
    in
    lib.concatLists (
      lib.mapAttrsToList (
        instanceName: instance:
        if builtins.isAttrs instance && (instance.project or null) == "lab-ai" then
          checkInstance instanceName instance
        else
          [ ]
      ) (config.resource.incus_instance or { })
    );

  unixCharAssertions = map (message: {
    assertion = false;
    inherit message;
  }) unixCharViolations;

  checkedMeta =
    if unixCharViolations == [ ] then
      {
        incusUnits = units;
        inherit exposedPorts;
      }
    else
      throw (
        "\nFailed assertions:\n" + lib.concatMapStringsSep "\n" (message: "- ${message}") unixCharViolations
      );

  exposedPorts = lib.foldlAttrs (
    acc: _name: c:
    lib.foldl' (
      acc: p:
      let
        remote =
          acc.${c.remote} or {
            tcp = [ ];
            udp = [ ];
          };
      in
      acc
      // {
        ${c.remote} = remote // {
          ${p.protocol} = remote.${p.protocol} ++ [
            {
              inherit (p) port interfaces;
            }
          ];
        };
      }
    ) acc c.ports
  ) { } config.nixosImages;

  imageArtifact = {
    container = nixos: {
      image = nixos.config.system.build.squashfs;
      metadata = nixos.config.system.build.metadata;
      toplevel = nixos.config.system.build.toplevel;
      data_path = "${nixos.config.system.build.squashfs}/nixos-lxc-image-${system}.squashfs";
      metadata_path = "${nixos.config.system.build.metadata}/tarball/nixos-image-lxc-${nixos.config.system.nixos.version}-${system}.tar.xz";
    };
    virtual-machine = nixos: {
      image = nixos.config.system.build.repartImage;
      metadata = nixos.config.system.build.metadata;
      toplevel = nixos.config.system.build.toplevel;
      data_path = "${nixos.config.system.build.repartImage}/nixos.qcow2";
      metadata_path = "${nixos.config.system.build.metadata}/tarball/${nixos.config.image.baseName}.tar.xz";
    };
  };

  units = lib.mapAttrs (
    name: c:
    let
      nixos = build name c;
    in
    imageArtifact.${c.kind} nixos
    // {
      system = nixos // {
        __toString = _: nixos.config.system.build.toplevel.drvPath;
      };
    }
  ) config.nixosImages;
in
{
  imports = map (name: ./. + "/${name}") folders;

  options.nixosImages = lib.mkOption {
    default = { };
    description = "NixOS-built images, each with an image resource and a default instance.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          configuration = lib.mkOption {
            type = lib.types.deferredModule;
            description = "NixOS module for this image. Can be a path or an inline module.";
          };
          kind = lib.mkOption {
            type = lib.types.enum [
              "container"
              "virtual-machine"
            ];
            default = "container";
          };
          remote = lib.mkOption {
            type = lib.types.str;
            default = "tiny1";
          };
          project = lib.mkOption {
            type = lib.types.str;
            default = defaultProject;
          };
          ports = lib.mkOption {
            description = "Host firewall ports for services this workload publishes.";
            type = lib.types.listOf (
              lib.types.submodule {
                options = {
                  port = lib.mkOption { type = lib.types.port; };
                  protocol = lib.mkOption {
                    type = lib.types.enum [
                      "tcp"
                      "udp"
                    ];
                    default = "tcp";
                  };
                  interfaces = lib.mkOption {
                    type = lib.types.listOf lib.types.str;
                    default = [ ];
                  };
                };
              }
            );
            default = [ ];
          };
        };
      }
    );
  };

  config = {
    _meta = checkedMeta;

    assertions = unixCharAssertions;

    variable.image_files = {
      type = "map(object({ data_path = string, metadata_path = string }))";
      description = "Store paths of the built NixOS images. Supplied by the flake apps, unset for validate.";
    };

    terraform.required_providers.incus = {
      source = "lxc/incus";
      version = "1.2.1";
    };

    # Credentials come from the environment (AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY),
    # never from committed config. Native state/plan encryption is configured
    # separately via TF_ENCRYPTION so the passphrase never reaches the store.
    terraform.backend.s3 = {
      bucket = "nix-config-tofu";
      key = "infra/terraform.tfstate";
      region = "us-east-1";
      endpoints.s3 = "http://tiny1.tail7dfc7.ts.net:8333";
      use_lockfile = true;
      use_path_style = true;
      skip_credentials_validation = true;
      skip_region_validation = true;
      skip_requesting_account_id = true;
      skip_metadata_api_check = true;
      # SeaweedFS does not implement the AWS chunked checksum trailer.
      skip_s3_checksum = true;
    };

    provider.incus = {
      default_remote = "tiny1";
      # The CI client certificate is minted out of band, trusted as a restricted
      # project-scoped cert by each host's preseed, and handed to the provider
      # through $INCUS_CONF.
      generate_client_certificates = false;
      accept_remote_certificate = true;
      remote =
        lib.mapAttrsToList (name: host: {
          inherit name;
          address = host.incusRemote;
        }) incusRemotes
        ++ [
          {
            name = "images";
            address = "https://images.linuxcontainers.org";
            protocol = "simplestreams";
            public = true;
          }
          {
            name = "oci-github";
            address = "https://ghcr.io";
            protocol = "oci";
            public = true;
          }
        ];
    };

    resource.incus_image = lib.mapAttrs (name: c: {
      inherit (c) remote;
      inherit (c) project;
      source_file = {
        data_path = "\${var.image_files[\"${name}\"].data_path}";
        metadata_path = "\${var.image_files[\"${name}\"].metadata_path}";
      };
      alias = [ { name = "nixos/custom/${name}"; } ];
    }) config.nixosImages;

    resource.incus_instance = lib.mapAttrs (
      name: c:
      {
        inherit name;
        inherit (c) remote;
        inherit (c) project;
        type = lib.mkDefault c.kind;
        image = lib.mkDefault "\${incus_image.${name}.fingerprint}";
      }
      // lib.optionalAttrs (c.kind == "container" && (c.remote == "tiny1" || c.project == "lab-ai")) {
        profiles = [ "nixos-container" ];
      }
    ) config.nixosImages;
  };
}
