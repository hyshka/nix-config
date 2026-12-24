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
        ({ config, ... }: {
          assertions = [
            {
              assertion = !config.services.openssh.enable;
              message = "workload ${name} must disable sshd";
            }
            {
              assertion = config.nix.enable;
              message = "workload ${name} must enable nix";
            }
            {
              assertion = config.system.switch.enable;
              message = "workload ${name} must enable system switch";
            }
            {
              assertion = config.system.disableInstallerTools;
              message = "workload ${name} must disable installer tools";
            }
            {
              assertion = !config.system.tools.nixos-rebuild.enable;
              message = "workload ${name} must disable nixos-rebuild";
            }
            {
              assertion = config.system.healthcheck.command != null;
              message = "workload ${name} must set system.healthcheck.command";
            }
            {
              assertion = !(builtins.elem 22 config.networking.firewall.allowedTCPPorts);
              message = "workload ${name} must not open TCP port 22";
            }
          ];
        })
        { nixpkgs.overlays = builtins.attrValues (import ../overlays { inherit inputs; }); }
      ];
      specialArgs = {
        inherit inputs;
        inherit workloadMetadata;
        workloadRemote = c.remote;
      };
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

  parseProxyEndpoint =
    value:
    if !builtins.isString value then
      null
    else
      let
        parts = builtins.match "^(tcp|udp):(.+):([0-9,]+)$" value;
      in
      if parts == null then
        null
      else
        let
          scheme = builtins.elemAt parts 0;
          portTexts = lib.splitString "," (builtins.elemAt parts 2);
        in
        if !builtins.all (token: builtins.match "[0-9]+" token != null) portTexts then
          null
        else
          let
            ports = map lib.toInt portTexts;
          in
          if !builtins.all (port: port >= 1 && port <= 65535) ports then
            null
          else
            {
              inherit scheme ports;
            };

  portType = lib.types.submodule {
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
  };

  declaredPortsFor =
    instanceName:
    let
      image = lib.attrByPath [ instanceName ] null config.nixosImages;
      imagePorts = if builtins.isAttrs image && image ? ports then image.ports else [ ];
    in
    imagePorts ++ (config.workloadPorts.${instanceName} or [ ]);

  proxyDeviceViolations =
    instanceName: device:
    let
      deviceName = if builtins.isString (device.name or null) then device.name else "<unnamed>";
      properties = if builtins.isAttrs (device.properties or null) then device.properties else { };
      prefix = ''incus_instance.${instanceName} device "${deviceName}"'';
      bindViolations =
        if (properties ? bind) && properties.bind != "host" then
          [
            ''${prefix}: proxy bind must be "host", got ${builtins.toJSON properties.bind}''
          ]
        else
          [ ];
      endpointViolations =
        side:
        if !(properties ? ${side}) then
          [ "${prefix}: proxy ${side} is missing" ]
        else
          let
            value = properties.${side};
          in
          if !builtins.isString value then
            [ "${prefix}: proxy ${side} must be a string endpoint, got ${builtins.typeOf value}" ]
          else if lib.hasPrefix "unix:" value then
            [
              "${prefix}: proxy ${side} uses forbidden unix: address ${builtins.toJSON value}"
            ]
          else if parseProxyEndpoint value == null then
            [
              "${prefix}: proxy ${side} endpoint ${builtins.toJSON value} must be tcp:<address>:<port>[,<port>...] or udp:<address>:<port>[,<port>...]"
            ]
          else
            [ ];
      listen = parseProxyEndpoint (properties.listen or null);
      declaredPorts = declaredPortsFor instanceName;
      listenPortViolations =
        if listen == null then
          [ ]
        else
          let
            undeclaredPorts = builtins.filter (
              port:
              !(lib.any (
                declared: declared.port == port && (declared.protocol or "tcp") == listen.scheme
              ) declaredPorts)
            ) listen.ports;
          in
          map (
            port:
            "${prefix}: proxy listen port ${listen.scheme}/${toString port} is not declared in nixosImages.${instanceName}.ports"
          ) undeclaredPorts;
    in
    bindViolations
    ++ endpointViolations "listen"
    ++ endpointViolations "connect"
    ++ listenPortViolations;

  proxyViolations = lib.concatLists (
    lib.mapAttrsToList (
      instanceName: instance:
      if !builtins.isAttrs instance then
        [ ]
      else
        let
          devices = instance.device or [ ];
          proxyDevices =
            if builtins.isList devices then
              builtins.filter (device: builtins.isAttrs device && (device.type or null) == "proxy") devices
            else
              [ ];
        in
        lib.concatMap (proxyDeviceViolations instanceName) proxyDevices
    ) (config.resource.incus_instance or { })
  );

  routeViolations =
    let
      instanceNames = builtins.attrNames (config.resource.incus_instance or { });

      orphaned = lib.concatMap (
        name:
        lib.optional (
          !builtins.elem name instanceNames
        ) "workloadRoutes.${name} does not match any resource.incus_instance"
      ) (builtins.attrNames config.workloadRoutes);

      inlineLabels = {
        tiny1 = [
          "hass"
          "grafana"
          "syncthing"
          "incus"
        ];
      };

      entries =
        lib.concatLists (
          lib.mapAttrsToList (
            name: workload:
            lib.mapAttrsToList (label: _route: {
              inherit label;
              inherit (workload) remote;
              source = "workload ${name}";
            }) workload.routes
          ) workloadMetadata
        )
        ++ lib.concatLists (
          lib.mapAttrsToList (
            remote: labels:
            map (label: {
              inherit remote label;
              source = "inline Caddy";
            }) labels
          ) inlineLabels
        );

      duplicates =
        lib.mapAttrsToList
          (
            _key: group:
            let
              first = builtins.head group;
            in
            "duplicate Caddy route label '${first.label}' on remote '${first.remote}': ${
              lib.concatStringsSep ", " (map (entry: entry.source) group)
            }"
          )
          (
            lib.filterAttrs (_key: group: builtins.length group > 1) (
              lib.groupBy (entry: "${entry.remote}/${entry.label}") entries
            )
          );
    in
    orphaned ++ duplicates;

  baseViolations =
    let
      labels = map baseImageLabel baseTargets;
    in
    lib.mapAttrsToList (_: group: "duplicate base image resource label '${builtins.head group}'") (
      lib.filterAttrs (_: group: builtins.length group > 1) (lib.groupBy (label: label) labels)
    );

  imageTagViolations = lib.concatMap (
    instanceName:
    let
      instance = (config.resource.incus_instance or { }).${instanceName} or { };
      image = if builtins.isAttrs instance then instance.image or null else null;
    in
    lib.optional (builtins.isString image && lib.hasInfix ":latest" image)
      "incus_instance.${instanceName} image ${builtins.toJSON image} must not use the :latest tag; pin a version tag or digest only"
  ) (builtins.attrNames (config.resource.incus_instance or { }));

  imageLifecycleViolations =
    let
      ignoresImage =
        instance:
        let
          lifecycle = instance.lifecycle or { };
          ignoreChanges = lifecycle.ignore_changes or [ ];
        in
        builtins.isList ignoreChanges && lib.elem "image" ignoreChanges;
      instances = config.resource.incus_instance or { };
      generatedViolations = lib.concatMap (
        name:
        lib.optional (!ignoresImage (instances.${name} or { }))
          "generated NixOS instance ${name} must list \"image\" in lifecycle.ignore_changes; add it so tofu does not replace the instance on image changes"
      ) (builtins.attrNames config.nixosImages);
      nonGeneratedViolations = lib.concatMap (
        name:
        lib.optional (!(config.nixosImages ? ${name}) && ignoresImage instances.${name})
          "instance ${name} is not a generated NixOS instance and must not list \"image\" in lifecycle.ignore_changes; remove it so image changes still replace the instance"
      ) (builtins.attrNames instances);
    in
    generatedViolations ++ nonGeneratedViolations;

  imageAliasViolations = lib.concatMap (
    name:
    let
      c = config.nixosImages.${name};
      expected = "nixos/base/${c.kind}";
      actual = (config.resource.incus_instance.${name} or { }).image or null;
    in
    lib.optional (actual != expected)
      "generated NixOS instance ${name} must use image ${builtins.toJSON expected}, got ${builtins.toJSON actual}"
  ) (builtins.attrNames config.nixosImages);

  baseTargetViolations = lib.concatMap (
    name:
    let
      c = config.nixosImages.${name};
      key = "${c.remote}/${c.project}/${c.kind}";
    in
    lib.optional ((incusBaseImageResources.${key} or null) == null)
      "nixosImages.${name} targets ${key}, which has no base target in workloads/base-targets.nix; add a matching remote/project/kind entry or change the workload"
  ) (builtins.attrNames config.nixosImages);

  storageVolumes = config.resource.incus_storage_volume or { };

  storageVolumeAttached =
    key: volume:
    if !builtins.isAttrs volume then
      false
    else
      let
        volumeName = volume.name or key;
        instances = config.resource.incus_instance or { };
      in
      lib.any (
        instance:
        builtins.isAttrs instance
        && (
          let
            devices = instance.device or [ ];
            deviceList = if builtins.isList devices then devices else [ ];
          in
          lib.any (
            device:
            let
              properties = device.properties or null;
            in
            builtins.isAttrs device
            && (device.type or null) == "disk"
            && builtins.isAttrs properties
            && (properties.source or null) == volumeName
          ) deviceList
        )
      ) (builtins.attrValues instances);

  volumeGuardViolations = lib.concatMap (
    key:
    let
      volume = storageVolumes.${key};
      guarded = builtins.isAttrs volume && ((volume.lifecycle or { }).prevent_destroy or null) == true;
    in
    lib.optional (!guarded) "incus_storage_volume.${key} must set lifecycle.prevent_destroy = true"
  ) (builtins.attrNames storageVolumes);

  volumeAttachmentViolations = lib.concatMap (
    key:
    let
      volume = storageVolumes.${key};
    in
    lib.optional (
      !storageVolumeAttached key volume
    ) "incus_storage_volume.${key} is not attached to any incus_instance; remove it with its workload"
  ) (builtins.attrNames storageVolumes);

  allViolations =
    unixCharViolations
    ++ proxyViolations
    ++ routeViolations
    ++ baseViolations
    ++ imageTagViolations
    ++ imageLifecycleViolations
    ++ imageAliasViolations
    ++ baseTargetViolations
    ++ volumeGuardViolations
    ++ volumeAttachmentViolations;

  unitAssertions = map (message: {
    assertion = false;
    inherit message;
  }) allViolations;

  upgradeTiers = import ./upgrade-tiers.nix {
    workloads = lib.mapAttrs (_: c: {
      inherit (c) critical hold;
    }) config.nixosImages;
  };

  checkedMeta = lib.asserts.checkAssertWarn unitAssertions [ ] {
    incusUnits = units;
    inherit exposedPorts;
    inherit workloadMetadata;
    inherit incusBaseImageResources;
    inherit upgradeTiers;
  };

  portDeclarations =
    lib.mapAttrsToList (_: c: {
      inherit (c) remote ports;
    }) config.nixosImages
    ++ lib.mapAttrsToList (name: ports: {
      remote = (config.resource.incus_instance.${name} or { }).remote or "tiny1";
      inherit ports;
    }) config.workloadPorts;

  exposedPorts = lib.foldl' (
    acc: declaration:
    lib.foldl' (
      acc: p:
      let
        remote =
          acc.${declaration.remote} or {
            tcp = [ ];
            udp = [ ];
          };
      in
      acc
      // {
        ${declaration.remote} = remote // {
          ${p.protocol} = remote.${p.protocol} ++ [
            {
              inherit (p) port interfaces;
            }
          ];
        };
      }
    ) acc declaration.ports
  ) { } portDeclarations;

  workloadMetadata = lib.mapAttrs (name: instance: {
    inherit (instance) remote project;
    routes = lib.mapAttrs (label: route: {
      host = "${label}.home.hyshka.com";
      upstream = "http://${name}.incus:${toString route.port}";
    }) (config.workloadRoutes.${name} or { });
  }) config.resource.incus_instance;

  baseTargets = import ./base-targets.nix;

  baseImageLabel = target: "base-${target.kind}-${target.remote}-${target.project}";

  baseImageResources = lib.listToAttrs (
    map (
      target:
      let
        label = baseImageLabel target;
        system = hostRegistry.${target.remote}.system;
      in
      {
        name = label;
        value = {
          inherit (target) remote project;
          source_file = {
            data_path = "\${var.base_image_files[\"${system}/${target.kind}\"].data_path}";
            metadata_path = "\${var.base_image_files[\"${system}/${target.kind}\"].metadata_path}";
          };
          alias = [ { name = "nixos/base/${target.kind}"; } ];
        };
      }
    ) baseTargets
  );

  incusBaseImageResources = lib.listToAttrs (
    map (target: {
      name = "${target.remote}/${target.project}/${target.kind}";
      value = "incus_image.${baseImageLabel target}";
    }) baseTargets
  );

  units = lib.mapAttrs (
    name: c:
    let
      nixos = build name c;
    in
    {
      system = nixos // {
        __toString = _: nixos.config.system.build.toplevel.drvPath;
      };
      toplevel = nixos.config.system.build.toplevel;
    }
  ) config.nixosImages;
in
{
  imports = map (name: ./. + "/${name}") folders;

  options.nixosImages = lib.mkOption {
    default = { };
    description = "Generated NixOS workloads, each with a base-image-backed instance.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          configuration = lib.mkOption {
            type = lib.types.deferredModule;
            description = "NixOS module for this workload. Can be a path or an inline module.";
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
            type = lib.types.listOf portType;
            default = [ ];
          };
          critical = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          hold = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
        };
      }
    );
  };

  options.workloadPorts = lib.mkOption {
    default = { };
    description = "Host firewall ports for OCI workloads, keyed by workload. Also declares their proxy listen ports for validation.";
    type = lib.types.attrsOf (lib.types.listOf portType);
  };

  options.workloadRoutes = lib.mkOption {
    default = { };
    description = "HTTP routes exposed by each workload through the host Caddy ingress, keyed by workload and DNS label.";
    type = lib.types.attrsOf (
      lib.types.attrsOf (
        lib.types.submodule {
          options.port = lib.mkOption {
            type = lib.types.port;
            description = "HTTP port the workload listens on inside the local Incus bridge.";
          };
        }
      )
    );
  };

  config = {
    _meta = checkedMeta;

    assertions = unitAssertions;

    variable.base_image_files = {
      type = "map(object({ data_path = string, metadata_path = string }))";
      description = "Store paths of the built generic Incus base images, keyed by <system>/<kind>. Supplied by the flake apps, unset for validate.";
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
            name = "oci-docker";
            address = "https://docker.io";
            protocol = "oci";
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

    resource.incus_image = baseImageResources;

    resource.incus_instance = lib.mapAttrs (
      name: c:
      let
        baseKey = "${c.remote}/${c.project}/${c.kind}";
        baseResource = incusBaseImageResources.${baseKey} or null;
      in
      {
        inherit name;
        inherit (c) remote;
        inherit (c) project;
        type = lib.mkDefault c.kind;
        image = "nixos/base/${c.kind}";
        lifecycle.ignore_changes = [ "image" ];
      }
      // lib.optionalAttrs (baseResource != null) {
        depends_on = [ baseResource ];
      }
      // lib.optionalAttrs (c.kind == "container" && (c.remote == "tiny1" || c.project == "lab-ai")) {
        profiles = [ "nixos-container" ];
      }
    ) config.nixosImages;
  };
}
