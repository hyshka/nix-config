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
  platform = import ../platform.nix;
  tiny1IncusIds = import ../hosts/nixos/tiny1/incus-ids.nix;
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
            {
              assertion = config.sops.age.keyFile == platform.sopsKeyPath;
              message = "workload ${name} must set sops.age.keyFile to ${platform.sopsKeyPath}";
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
        ++ map (route: {
          inherit (route) remote label;
          source = "inline Caddy";
        }) platform.inlineRoutes;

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
      "nixosImages.${name} targets ${key}, which has no base target in platform.baseTargets (platform.nix); add a matching remote/project/kind entry or change the workload"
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

  identityMediaGid = platform.ids.mediaGid;

  workloadIdmapAllowlists = {
    media-arr = [
      "uid 274 274"
      "uid 275 275"
      "uid 997 997"
      "uid 998 998"
      "uid 61654 61654"
      "gid ${toString identityMediaGid} ${toString identityMediaGid}"
    ];
    calibre = [ "gid ${toString identityMediaGid} ${toString identityMediaGid}" ];
    media-download = [ "gid ${toString identityMediaGid} ${toString identityMediaGid}" ];
    jellyfin = [ "gid ${toString identityMediaGid} ${toString identityMediaGid}" ];
    bindery = [
      "uid 999 999"
      "gid ${toString identityMediaGid} ${toString identityMediaGid}"
    ];
    pinchflat = [ "gid ${toString identityMediaGid} ${toString identityMediaGid}" ];
    immich = [ "both 999 999" ];
  };

  workloadAccountIds = {
    bindery = {
      ociUid = [ 999 ];
      ociGid = [ identityMediaGid ];
      initialUid = [ 999 ];
      initialGid = [ identityMediaGid ];
    };
    pinchflat = {
      ociUid = [ 998 ];
      ociGid = [ identityMediaGid ];
      initialUid = [ 998 ];
      initialGid = [ identityMediaGid ];
    };
    immich-kiosk = {
      ociUid = [ 65532 ];
      ociGid = [ 65532 ];
    };
  };

  hostIdmapPolicies = {
    tiny1 = {
      allowlists = tiny1IncusIds.idmapAllowlists;
      subUidRanges = map (r: {
        first = r.startUid;
        last = r.startUid + r.count - 1;
      }) tiny1IncusIds.subUidRanges;
      subGidRanges = map (r: {
        first = r.startGid;
        last = r.startGid + r.count - 1;
      }) tiny1IncusIds.subGidRanges;
    };
  };

  parseIdentityDecimal =
    s:
    if builtins.isInt s then
      if s >= 0 then s else null
    else if builtins.isString s then
      let
        m = builtins.match "0*([0-9]+)" s;
      in
      if m == null then null else builtins.fromJSON (builtins.head m)
    else
      null;

  parseIdentityRange =
    s:
    if !builtins.isString s then
      null
    else
      let
        single = builtins.match "([0-9]+)" s;
        pair = builtins.match "([0-9]+)-([0-9]+)" s;
      in
      if single != null then
        let
          n = parseIdentityDecimal (builtins.head single);
        in
        {
          first = n;
          last = n;
          count = 1;
        }
      else if pair != null then
        let
          a = parseIdentityDecimal (builtins.elemAt pair 0);
          b = parseIdentityDecimal (builtins.elemAt pair 1);
        in
        if a != null && b != null && a <= b then
          {
            first = a;
            last = b;
            count = b - a + 1;
          }
        else
          null
      else
        null;

  parseIdmapAllowlist =
    text:
    if !builtins.isString text then
      null
    else
      let
        tokens = builtins.filter (t: t != "") (map lib.trim (lib.splitString "," text));
        ranges = map parseIdentityRange tokens;
      in
      if builtins.any (r: r == null) ranges then null else ranges;

  parseRawIdmapLine =
    rawLine:
    let
      line = lib.trim rawLine;
      tokens = lib.splitString " " line;
      kind = if builtins.length tokens > 0 then builtins.elemAt tokens 0 else "";
      hostRange =
        if builtins.length tokens >= 2 then parseIdentityRange (builtins.elemAt tokens 1) else null;
      nsRange =
        if builtins.length tokens >= 3 then parseIdentityRange (builtins.elemAt tokens 2) else null;
    in
    if line == "" then
      null
    else if builtins.length tokens != 3 then
      {
        error = "expected 3 fields '<uid|gid|both> <host> <container>'";
        inherit line;
      }
    else if
      !(builtins.elem kind [
        "uid"
        "gid"
        "both"
      ])
    then
      {
        error = "type must be uid, gid, or both";
        inherit line;
      }
    else if hostRange == null || nsRange == null then
      {
        error = "invalid id or range (expected non-negative N or A-B with A <= B)";
        inherit line;
      }
    else if hostRange.count != nsRange.count then
      {
        error = "host and container ranges have different sizes";
        inherit line;
      }
    else
      {
        value = {
          inherit kind line;
          hostFirst = hostRange.first;
          hostLast = hostRange.last;
          containerFirst = nsRange.first;
          containerLast = nsRange.last;
        };
      };

  parseRawIdmap =
    text:
    if !builtins.isString text then
      [
        {
          error = "raw.idmap must be a string";
          line = builtins.toJSON text;
        }
      ]
    else
      builtins.filter (x: x != null) (map parseRawIdmapLine (lib.splitString "\n" text));

  expandRawIdmapEntry =
    entry:
    let
      base = builtins.removeAttrs entry [
        "kind"
        "line"
      ];
    in
    if entry.kind == "both" then
      [
        (base // { kind = "uid"; })
        (base // { kind = "gid"; })
      ]
    else
      [ (base // { inherit (entry) kind; }) ];

  idmapRangeCoveredByAny =
    inner: ranges: builtins.any (r: inner.first >= r.first && inner.last <= r.last) ranges;

  allowedAccountIdsFor = workload: field: lib.attrByPath [ workload field ] [ ] workloadAccountIds;

  checkNonZeroAllowedNumber =
    targetLabel: workloadName: fieldLabel: allowed: value:
    let
      n = parseIdentityDecimal value;
    in
    if n == null then
      [
        "identity: ${targetLabel} ${fieldLabel} ${builtins.toJSON value} is not a non-negative integer for workload ${workloadName}"
      ]
    else
      lib.optional (n == 0 || !(builtins.elem n allowed))
        "identity: ${targetLabel} ${fieldLabel} ${toString n} is not an allowed non-zero value for workload ${workloadName} (allowed: ${lib.concatStringsSep "," (map toString allowed)})";

  instanceIdentityViolations =
    instanceName: instance:
    if !builtins.isAttrs instance then
      [ ]
    else
      let
        instanceConfig = if builtins.isAttrs (instance.config or null) then instance.config else { };
        target = "incus_instance.${instanceName}";
        project = if builtins.isString (instance.project or null) then instance.project else "default";
        remote = if builtins.isString (instance.remote or null) then instance.remote else "tiny1";
        hostPolicy = lib.attrByPath [ remote ] null hostIdmapPolicies;
        projectAllowlist =
          if hostPolicy != null then lib.attrByPath [ "allowlists" project ] null hostPolicy else null;

        uidAllow = if projectAllowlist != null then parseIdmapAllowlist projectAllowlist.uid else null;
        gidAllow = if projectAllowlist != null then parseIdmapAllowlist projectAllowlist.gid else null;

        allowedIdmapEntries = lib.concatMap (
          line:
          lib.concatMap (item: if item ? value then expandRawIdmapEntry item.value else [ ]) (
            parseRawIdmap line
          )
        ) (lib.attrByPath [ instanceName ] [ ] workloadIdmapAllowlists);

        hostRangeText =
          e:
          if e.hostFirst == e.hostLast then
            toString e.hostFirst
          else
            "${toString e.hostFirst}-${toString e.hostLast}";

        checkExpanded =
          entry:
          lib.concatMap (
            sub:
            let
              isUid = sub.kind == "uid";
              allowRanges = if isUid then uidAllow else gidAllow;
              subRanges =
                if hostPolicy == null then
                  null
                else if isUid then
                  hostPolicy.subUidRanges
                else
                  hostPolicy.subGidRanges;
              allowKey = if isUid then "restricted.idmap.uid" else "restricted.idmap.gid";
              subKey = if isUid then "subUidRanges" else "subGidRanges";
              kindLabel = if isUid then "uid" else "gid";
              subHost = {
                first = sub.hostFirst;
                last = sub.hostLast;
              };
            in
            lib.optional (allowRanges != null && !(idmapRangeCoveredByAny subHost allowRanges))
              "identity: ${target} raw.idmap line \"${entry.line}\" host ${kindLabel} range ${hostRangeText sub} is outside ${allowKey} for project ${project}"
            ++
              lib.optional (subRanges != null && !(idmapRangeCoveredByAny subHost subRanges))
                "identity: ${target} raw.idmap line \"${entry.line}\" host ${kindLabel} range ${hostRangeText sub} is outside root ${subKey}"
            ++
              lib.optional (!(builtins.elem sub allowedIdmapEntries))
                "identity: ${target} raw.idmap line \"${entry.line}\" mapping ${sub.kind} ${hostRangeText sub} -> ${toString sub.containerFirst} is not allowed for workload ${instanceName}"
          ) (expandRawIdmapEntry entry);

        idmapViolations =
          if !(builtins.hasAttr "raw.idmap" instanceConfig) then
            [ ]
          else
            let
              parsed = parseRawIdmap instanceConfig."raw.idmap";
              itemViolations = lib.concatMap (
                item:
                if item ? error then
                  [ "identity: ${target} raw.idmap invalid line \"${item.line}\": ${item.error}" ]
                else
                  lib.optional (
                    item.value.hostFirst == 0
                  ) "identity: ${target} raw.idmap line \"${item.value.line}\" maps host id 0"
                  ++ lib.optional (
                    item.value.containerFirst == 0
                  ) "identity: ${target} raw.idmap line \"${item.value.line}\" maps container id 0"
                  ++ checkExpanded item.value
              ) parsed;
            in
            lib.optional (projectAllowlist == null)
              "identity: ${target} raw.idmap has no host-owned restricted.idmap allowlist for remote ${remote} project ${project}"
            ++ itemViolations;

        checkInstanceField =
          fieldKey: allowedField:
          if !(builtins.hasAttr fieldKey instanceConfig) then
            [ ]
          else
            checkNonZeroAllowedNumber target instanceName fieldKey
              (allowedAccountIdsFor instanceName allowedField)
              instanceConfig.${fieldKey};

        ociViolations = checkInstanceField "oci.uid" "ociUid" ++ checkInstanceField "oci.gid" "ociGid";
      in
      idmapViolations ++ ociViolations;

  volumeIdentityViolations =
    key: volume:
    if !builtins.isAttrs volume then
      [ ]
    else
      let
        volumeConfig = if builtins.isAttrs (volume.config or null) then volume.config else { };
        volumeName = if builtins.isString (volume.name or null) then volume.name else key;
        target = "incus_storage_volume.${key}";
        instances = config.resource.incus_instance or { };
        attachedNames = builtins.filter (
          iname:
          let
            inst = instances.${iname};
            devices =
              if builtins.isAttrs inst && builtins.isList (inst.device or null) then inst.device else [ ];
          in
          builtins.any (
            d:
            builtins.isAttrs d
            && (d.type or null) == "disk"
            && builtins.isAttrs (d.properties or null)
            && (d.properties.source or null) == volumeName
          ) devices
        ) (builtins.attrNames instances);

        checkVolumeField =
          fieldKey: allowedField:
          if !(builtins.hasAttr fieldKey volumeConfig) then
            [ ]
          else
            let
              allowedPerInstance = map (iname: allowedAccountIdsFor iname allowedField) attachedNames;
              value = builtins.getAttr fieldKey volumeConfig;
              n = parseIdentityDecimal value;
              displayAllowed = lib.unique (lib.concatLists allowedPerInstance);
            in
            if n == null then
              [
                "identity: ${target} ${fieldKey} ${builtins.toJSON value} is not a non-negative integer"
              ]
            else
              lib.optional
                (
                  n == 0
                  || attachedNames == [ ]
                  || !(builtins.all (allowed: builtins.elem n allowed) allowedPerInstance)
                )
                "identity: ${target} ${fieldKey} ${toString n} is not an allowed non-zero value for attached workload(s) ${lib.concatStringsSep "," attachedNames} (allowed: ${lib.concatStringsSep "," (map toString displayAllowed)})";
      in
      checkVolumeField "initial.uid" "initialUid" ++ checkVolumeField "initial.gid" "initialGid";

  identityAllowlistViolations =
    lib.concatLists (
      lib.mapAttrsToList instanceIdentityViolations (config.resource.incus_instance or { })
    )
    ++ lib.concatLists (lib.mapAttrsToList volumeIdentityViolations storageVolumes);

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
    ++ volumeAttachmentViolations
    ++ identityAllowlistViolations;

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

  inherit (platform) baseTargets;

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
      inherit (platform.state) bucket;
      key = platform.state.key;
      region = "us-east-1";
      endpoints.s3 = platform.state.endpoint;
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
