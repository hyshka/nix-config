{ lib }:
let
  platform = import ../platform.nix;
  tiny1IncusIds = import ../hosts/nixos/tiny1/incus-ids.nix;
  resources = import ./resources.nix { inherit lib; };
  projectMod = import ./project.nix { inherit lib; };
  contract = import ./contract.nix;
  closureWorkloads = workloads: lib.filterAttrs (_: workload: contract.isClosure workload) workloads;

  ociToolsVolume = "oci-tools-sops";
  ociToolsRemote = "tiny1";
  ociToolsProject = "lab-default";
  sopsEntrypointMarker = "/tools/sops";
  sopsKeyFileKey = "environment.SOPS_AGE_KEY_FILE";

  platformBaseImages = lib.genAttrs (map (
    target: resources.baseImageLabel target
  ) platform.baseTargets) (_: true);

  deviceListOf =
    instance:
    if builtins.isAttrs instance && builtins.isList (instance.device or null) then
      instance.device
    else
      [ ];

  instanceConfigOf =
    instance:
    if builtins.isAttrs instance && builtins.isAttrs (instance.config or null) then
      instance.config
    else
      { };

  diskDeviceSources =
    instance:
    map (device: device.properties.source or null) (
      builtins.filter (
        device:
        builtins.isAttrs device
        && (device.type or null) == "disk"
        && builtins.isAttrs (device.properties or null)
      ) (deviceListOf instance)
    );

  unixCharViolations =
    {
      instances ? { },
      ...
    }:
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
      ) instances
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

  proxyViolations =
    {
      instances ? { },
      workloads ? { },
      ...
    }:
    let
      declaredPortsFor =
        instanceName:
        let
          workload = workloads.${instanceName} or null;
        in
        if workload == null then [ ] else workload.ports or [ ];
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
                "${prefix}: proxy listen port ${listen.scheme}/${toString port} is not declared in workloads.${instanceName}.ports"
              ) undeclaredPorts;
        in
        bindViolations
        ++ endpointViolations "listen"
        ++ endpointViolations "connect"
        ++ listenPortViolations;
    in
    lib.concatLists (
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
      ) instances
    );

  routeViolations =
    args@{
      workloads ? { },
      instances ? { },
      inlineRoutes ? platform.inlineRoutes,
      ...
    }:
    let
      workloadMetadata = args.workloadMetadata or (projectMod.workloadMetadata { inherit workloads; });

      orphaned = lib.concatMap (
        name:
        let
          routes = workloadMetadata.${name}.routes or { };
        in
        lib.optional (routes != { } && !(instances ? ${name}))
          "workloads.${name} declares Caddy route label(s) ${lib.concatStringsSep ", " (builtins.attrNames routes)} but there is no resource.incus_instance.${name}"
      ) (builtins.attrNames workloadMetadata);

      inlineUpstreamHost =
        route:
        let
          upstream = route.upstream or null;
        in
        if !builtins.isString upstream then
          null
        else
          let
            parts = builtins.match "^[a-zA-Z][a-zA-Z0-9+.-]*://([^/:]+).*$" upstream;
          in
          if parts == null then null else builtins.head parts;

      inlineInstanceTarget =
        route:
        let
          host = inlineUpstreamHost route;
        in
        if host == null || !lib.hasSuffix ".incus" host then
          null
        else
          let
            name = lib.removeSuffix ".incus" host;
          in
          if name == (route.label or null) || (workloads ? ${name}) then name else null;

      inlineOrphaned = lib.concatMap (
        route:
        let
          target = inlineInstanceTarget route;
        in
        lib.optional (target != null && !(instances ? ${target}))
          "inline Caddy route '${route.label}' on remote '${route.remote}' points at ${target}.incus, but there is no resource.incus_instance.${target}"
      ) inlineRoutes;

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
        }) inlineRoutes;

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
    orphaned ++ inlineOrphaned ++ duplicates;

  baseViolations =
    {
      baseTargets ? platform.baseTargets,
      ...
    }:
    let
      inherit (resources) baseImageLabel;
      labels = map baseImageLabel baseTargets;
    in
    lib.mapAttrsToList (_: group: "duplicate base image resource label '${builtins.head group}'") (
      lib.filterAttrs (_: group: builtins.length group > 1) (lib.groupBy (label: label) labels)
    );

  ociImageReferencePinned =
    image:
    if !builtins.isString image then
      false
    else
      let
        parts = builtins.match "^oci-[^:]+:(.+)$" image;
      in
      if parts == null then
        true
      else
        let
          reference = builtins.head parts;
          atParts = lib.splitString "@" reference;
          digest = if builtins.length atParts > 1 then builtins.elemAt atParts 1 else "";
          hasDigest = digest != "" && lib.hasInfix ":" digest && !(lib.hasSuffix ":" digest);
          namePart = builtins.head atParts;
          lastSegment = lib.last (lib.splitString "/" namePart);
          tagParts = lib.splitString ":" lastSegment;
          hasTag = builtins.length tagParts > 1 && lib.last tagParts != "";
        in
        hasDigest || hasTag;

  imageTagViolations =
    {
      instances ? { },
      ...
    }:
    lib.concatMap (
      instanceName:
      let
        instance = instances.${instanceName} or { };
        image = if builtins.isAttrs instance then instance.image or null else null;
      in
      lib.optional (builtins.isString image && lib.hasInfix ":latest" image)
        "incus_instance.${instanceName} image ${builtins.toJSON image} must not use the :latest tag; pin a version tag or digest only"
      ++ lib.optional (
        builtins.isString image && !(ociImageReferencePinned image)
      ) "incus_instance.${instanceName} image ${builtins.toJSON image} must be pinned by tag or digest"
    ) (builtins.attrNames instances);

  imageLifecycleViolations =
    {
      instances ? { },
      workloads ? { },
      ...
    }:

    let
      ignoresImage =
        instance:
        let
          lifecycle = instance.lifecycle or { };
          ignoreChanges = lifecycle.ignore_changes or [ ];
        in
        builtins.isList ignoreChanges && lib.elem "image" ignoreChanges;
      closureNames = builtins.attrNames (closureWorkloads workloads);
      isClosureName = name: builtins.elem name closureNames;
      generatedViolations = lib.concatMap (
        name:
        lib.optional (!ignoresImage (instances.${name} or { }))
          "generated NixOS instance ${name} must list \"image\" in lifecycle.ignore_changes; add it so tofu does not replace the instance on image changes"
      ) closureNames;
      nonGeneratedViolations = lib.concatMap (
        name:
        lib.optional (!isClosureName name && ignoresImage instances.${name})
          "instance ${name} is not a generated NixOS instance and must not list \"image\" in lifecycle.ignore_changes; remove it so image changes still replace the instance"
      ) (builtins.attrNames instances);
    in
    generatedViolations ++ nonGeneratedViolations;

  imageAliasViolations =
    {
      instances ? { },
      workloads ? { },
      ...
    }:
    lib.concatMap (
      name:
      let
        workload = workloads.${name};
        isClosure = contract.isClosure workload;
        expected =
          if isClosure then
            "nixos/base/${contract.nixosKind workload.runtime}"
          else if (workload.oci or null) == null then
            null
          else
            workload.oci.image;
        actual = (instances.${name} or { }).image or null;
        label = if isClosure then "generated NixOS instance" else "generated OCI instance";
      in
      lib.optional (
        expected != null && actual != expected
      ) "${label} ${name} must use image ${builtins.toJSON expected}, got ${builtins.toJSON actual}"
    ) (builtins.attrNames workloads);

  baseTargetViolations =
    {
      workloads ? { },
      baseTargets ? platform.baseTargets,
      ...
    }:
    let
      validKeys = map (t: "${t.remote}/${t.project}/${t.kind}") baseTargets;
    in
    lib.concatMap (
      name:
      let
        workload = workloads.${name};
        key = "${workload.remote or "tiny1"}/${
          workload.project or "lab-default"
        }/${contract.nixosKind workload.runtime}";
      in
      lib.optional (!(builtins.elem key validKeys))
        "workloads.${name} targets ${key}, which has no base target in platform.baseTargets (platform.nix); add a matching remote/project/kind entry or change the workload"
    ) (builtins.attrNames (closureWorkloads workloads));

  contractViolations =
    {
      workloads ? { },
      hosts ? platform.hosts,
      ...
    }:
    lib.concatLists (
      lib.mapAttrsToList (
        name: workload:
        let
          remote = workload.remote or "tiny1";
          project = workload.project or "lab-default";
          profile = workload.profile or null;
          tier = workload.tier or null;
          nixos = workload.nixos or null;
          oci = workload.oci or null;
          host = hosts.${remote} or null;
          hostProject = if host == null then null else host.projects.${project} or null;
          allowedProfiles = if hostProject == null then [ ] else hostProject.profiles;
          isClosure = contract.isClosure workload;
        in
        lib.optional (
          host == null
        ) "workloads.${name} targets remote ${remote}, which platform.hosts does not declare"
        ++ lib.optional (
          host != null && hostProject == null
        ) "workloads.${name} targets project ${project} on ${remote}, which platform.hosts does not declare"
        ++
          lib.optional (profile != null && !(builtins.elem profile allowedProfiles))
            "workloads.${name} profile ${builtins.toJSON profile} is not in platform.hosts.${remote}.projects.${project}.profiles (allowed: ${lib.concatStringsSep ", " allowedProfiles})"
        ++ lib.optional (
          isClosure && nixos == null
        ) "workloads.${name} runtime ${workload.runtime} must set nixos.configuration"
        ++ lib.optional (
          isClosure && oci != null
        ) "workloads.${name} runtime ${workload.runtime} must not set oci"
        ++ lib.optional (!isClosure && oci == null) "workloads.${name} runtime oci must set oci.image"
        ++ lib.optional (!isClosure && nixos != null) "workloads.${name} runtime oci must not set nixos"
        ++ lib.optional (
          !isClosure && tier != null
        ) "workloads.${name} runtime oci must not set tier; OCI workloads activate at apply time"
      ) workloads
    );

  volumeGuardViolations =
    {
      storageVolumes ? { },
      ...
    }:
    lib.concatMap (
      key:
      let
        volume = storageVolumes.${key};
        guarded = builtins.isAttrs volume && ((volume.lifecycle or { }).prevent_destroy or null) == true;
      in
      lib.optional (!guarded) "incus_storage_volume.${key} must set lifecycle.prevent_destroy = true"
    ) (builtins.attrNames storageVolumes);

  volumeAttachmentViolations =
    {
      instances ? { },
      storageVolumes ? { },
      ...
    }:
    let
      storageVolumeAttached =
        key: volume:
        if !builtins.isAttrs volume then
          false
        else
          let
            volumeName = volume.name or key;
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
    in
    lib.concatMap (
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

  defaultHostIdmapPolicies = {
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
    policies: instanceName: instance:
    if !builtins.isAttrs instance then
      [ ]
    else
      let
        instanceConfig = if builtins.isAttrs (instance.config or null) then instance.config else { };
        target = "incus_instance.${instanceName}";
        project = if builtins.isString (instance.project or null) then instance.project else "default";
        remote = if builtins.isString (instance.remote or null) then instance.remote else "tiny1";
        hostPolicy = lib.attrByPath [ remote ] null policies;
        projectAllowlist =
          if hostPolicy != null then lib.attrByPath [ "allowlists" project ] null hostPolicy else null;
        allowlistValue =
          field:
          if builtins.isAttrs projectAllowlist && builtins.hasAttr field projectAllowlist then
            builtins.getAttr field projectAllowlist
          else
            null;

        uidAllow = if projectAllowlist != null then parseIdmapAllowlist (allowlistValue "uid") else null;
        gidAllow = if projectAllowlist != null then parseIdmapAllowlist (allowlistValue "gid") else null;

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
    instances: key: volume:
    if !builtins.isAttrs volume then
      [ ]
    else
      let
        volumeConfig = if builtins.isAttrs (volume.config or null) then volume.config else { };
        volumeName = if builtins.isString (volume.name or null) then volume.name else key;
        target = "incus_storage_volume.${key}";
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

  hostPolicyAllowlistViolations =
    policies:
    lib.concatLists (
      lib.mapAttrsToList (
        remote: policy:
        let
          allowlists =
            if builtins.isAttrs policy && builtins.isAttrs (policy.allowlists or null) then
              policy.allowlists
            else
              { };
        in
        lib.concatLists (
          lib.mapAttrsToList (
            project: allowlist:
            lib.concatMap
              (
                field:
                let
                  value =
                    if builtins.isAttrs allowlist && builtins.hasAttr field allowlist then
                      builtins.getAttr field allowlist
                    else
                      null;
                in
                lib.optional (parseIdmapAllowlist value == null)
                  "identity: platform host ${remote} restricted.idmap.${field} allowlist for project ${project} is invalid; expected comma-separated non-negative ids or A-B ranges, got ${builtins.toJSON value}"
              )
              [
                "uid"
                "gid"
              ]
          ) allowlists
        )
      ) policies
    );

  identityAllowlistViolations =
    {
      instances ? { },
      storageVolumes ? { },
      hostPolicies ? null,
      ...
    }:
    let
      policies = if hostPolicies == null then defaultHostIdmapPolicies else hostPolicies;
    in
    hostPolicyAllowlistViolations policies
    ++ lib.concatLists (lib.mapAttrsToList (instanceIdentityViolations policies) instances)
    ++ lib.concatLists (lib.mapAttrsToList (volumeIdentityViolations instances) storageVolumes);

  instanceDeclarationViolations =
    {
      instances ? { },
      workloads ? { },
      ...
    }:
    let
      instanceNames = builtins.attrNames instances;
      workloadNames = builtins.attrNames workloads;

      nameViolations = lib.concatMap (
        key:
        let
          instance = instances.${key};
          name = if builtins.isAttrs instance then instance.name or null else null;
        in
        lib.optional (
          name != key
        ) ''incus_instance.${key} must set name = "${key}", got ${builtins.toJSON name}''
      ) instanceNames;

      placementViolations = lib.concatMap (
        key:
        let
          instance = instances.${key};
          workload = workloads.${key} or null;
        in
        if workload == null || !builtins.isAttrs instance then
          [ ]
        else
          let
            expectedRemote = workload.remote or "tiny1";
            expectedProject = workload.project or "lab-default";
            actualRemote = instance.remote or null;
            actualProject = instance.project or null;
          in
          lib.optional (actualRemote != expectedRemote)
            "incus_instance.${key} remote ${builtins.toJSON actualRemote} must match workloads.${key}.remote ${builtins.toJSON expectedRemote}"
          ++
            lib.optional (actualProject != expectedProject)
              "incus_instance.${key} project ${builtins.toJSON actualProject} must match workloads.${key}.project ${builtins.toJSON expectedProject}"
      ) instanceNames;

      missingViolations = lib.concatMap (
        name:
        lib.optional (!(instances ? ${name})) "workloads.${name} has no resource.incus_instance.${name}"
      ) workloadNames;

      undeclaredViolations = lib.concatMap (
        key:
        lib.optional (!(workloads ? ${key})) "incus_instance.${key} is not a declared workload in workloads"
      ) instanceNames;
    in
    nameViolations ++ placementViolations ++ missingViolations ++ undeclaredViolations;

  volumeDeclarationViolations =
    {
      instances ? { },
      storageVolumes ? { },
      hosts ? platform.hosts,
      ...
    }:
    let
      instanceNames = builtins.attrNames instances;

      allowedPools =
        remote: project:
        let
          host = if builtins.isString remote then hosts.${remote} or null else null;
          projects =
            if builtins.isAttrs host && builtins.isAttrs (host.projects or null) then host.projects else { };
          hostProject =
            if builtins.isAttrs host && builtins.isString project then projects.${project} or null else null;
        in
        if builtins.isAttrs hostProject && builtins.isList (hostProject.pools or null) then
          hostProject.pools
        else
          null;

      poolViolationsFor =
        target: remote: project: pool:
        let
          allowed = allowedPools remote project;
        in
        if !builtins.isString pool then
          [ "${target} pool must be a string, got ${builtins.toJSON pool}" ]
        else if allowed != null && !(builtins.elem pool allowed) then
          [
            "${target} pool ${builtins.toJSON pool} is not accessible to project ${project} on remote ${remote} (allowed: ${lib.concatStringsSep ", " allowed})"
          ]
        else
          [ ];

      hostProjectPoolViolations = lib.concatLists (
        lib.mapAttrsToList (
          hostName: host:
          let
            hostPools =
              if builtins.isAttrs host && builtins.isAttrs (host.pools or null) then host.pools else { };
            projects =
              if builtins.isAttrs host && builtins.isAttrs (host.projects or null) then host.projects else { };
          in
          lib.concatLists (
            lib.mapAttrsToList (
              projectName: project:
              let
                pools =
                  if builtins.isAttrs project && builtins.isList (project.pools or null) then project.pools else [ ];
              in
              lib.concatMap (
                pool:
                lib.optional (!builtins.isString pool || !(builtins.hasAttr pool hostPools))
                  "platform.hosts.${hostName}.projects.${projectName}.pools references pool ${builtins.toJSON pool}, which platform.hosts.${hostName}.pools does not declare"
              ) pools
            ) projects
          )
        ) hosts
      );

      diskPoolViolations = lib.concatMap (
        instanceName:
        let
          instance = instances.${instanceName};
          placement = instancePlacement instanceName;
          devices =
            if builtins.isAttrs instance && builtins.isList (instance.device or null) then
              instance.device
            else
              [ ];
        in
        lib.concatMap (
          device:
          if
            builtins.isAttrs device
            && (device.type or null) == "disk"
            && builtins.isAttrs (device.properties or null)
            && builtins.hasAttr "pool" device.properties
          then
            let
              deviceName = if builtins.isString (device.name or null) then device.name else "<unnamed>";
            in
            poolViolationsFor ''incus_instance.${instanceName} device "${deviceName}"'' placement.remote
              placement.project
              device.properties.pool
          else
            [ ]
        ) devices
      ) instanceNames;

      attachingInstances =
        volumeName:
        builtins.filter (
          instanceName: builtins.elem volumeName (diskDeviceSources instances.${instanceName})
        ) instanceNames;

      instancePlacement =
        instanceName:
        let
          instance = instances.${instanceName};
        in
        {
          remote = if builtins.isAttrs instance then instance.remote or "tiny1" else "tiny1";
          project = if builtins.isAttrs instance then instance.project or "lab-default" else "lab-default";
        };

      placementText =
        remote: project:
        "${if remote == null then "<unset>" else remote}/${if project == null then "<unset>" else project}";

      violationsFor =
        key:
        let
          volume = storageVolumes.${key};
          isAttrs = builtins.isAttrs volume;
          name = if isAttrs then volume.name or null else null;
          remote = if isAttrs then volume.remote or null else null;
          project = if isAttrs then volume.project or null else null;
          pool = if isAttrs then volume.pool or null else null;
          host = if builtins.isString remote then hosts.${remote} or null else null;
          hostProject =
            if host == null || !builtins.isString project then null else host.projects.${project} or null;
          attachers = attachingInstances (if name == null then key else name);
          mismatched = builtins.filter (
            instanceName:
            let
              placement = instancePlacement instanceName;
            in
            placement.remote != remote || placement.project != project
          ) attachers;
        in
        lib.optional (
          name != key
        ) ''incus_storage_volume.${key} must set name = "${key}", got ${builtins.toJSON name}''
        ++ lib.optional (
          !builtins.isString remote
        ) "incus_storage_volume.${key} must set an explicit remote, got ${builtins.toJSON remote}"
        ++ lib.optional (
          !builtins.isString project
        ) "incus_storage_volume.${key} must set an explicit project, got ${builtins.toJSON project}"
        ++ lib.optional (
          !builtins.isString pool
        ) "incus_storage_volume.${key} must set an explicit pool, got ${builtins.toJSON pool}"
        ++ (
          if builtins.isString pool then
            poolViolationsFor "incus_storage_volume.${key}" remote project pool
          else
            [ ]
        )
        ++ lib.optional (
          builtins.isString remote && host == null
        ) "incus_storage_volume.${key} targets remote ${remote}, which platform.hosts does not declare"
        ++
          lib.optional (host != null && builtins.isString project && hostProject == null)
            "incus_storage_volume.${key} targets project ${project} on ${remote}, which platform.hosts does not declare"
        ++ map (
          instanceName:
          let
            placement = instancePlacement instanceName;
          in
          "incus_storage_volume.${key} is attached to incus_instance.${instanceName} in ${placementText placement.remote placement.project}, but the volume is declared in ${placementText remote project}"
        ) mismatched;
    in
    lib.concatMap violationsFor (builtins.attrNames storageVolumes)
    ++ diskPoolViolations
    ++ hostProjectPoolViolations;

  dependsOnViolations =
    {
      instances ? { },
      storageVolumes ? { },
      images ? platformBaseImages,
      ...
    }:
    let
      parseEntry =
        entry:
        if !builtins.isString entry then
          null
        else
          let
            parts = builtins.match "^([^.]+)\\.(.+)$" entry;
          in
          if parts == null then
            null
          else
            {
              type = builtins.elemAt parts 0;
              name = builtins.elemAt parts 1;
            };

      missingEntry =
        ownerLabel: entry:
        "${ownerLabel} depends_on entry ${builtins.toJSON entry} does not match any declared resource";

      entryViolations =
        ownerLabel: entry:
        let
          parsed = parseEntry entry;
        in
        if parsed == null then
          [ "${ownerLabel} depends_on entry ${builtins.toJSON entry} must be <resource_type>.<name>" ]
        else if parsed.type == "incus_instance" then
          lib.optional (!(instances ? ${parsed.name})) (missingEntry ownerLabel entry)
        else if parsed.type == "incus_storage_volume" then
          lib.optional (!(storageVolumes ? ${parsed.name})) (missingEntry ownerLabel entry)
        else if parsed.type == "incus_image" then
          lib.optional (!(images ? ${parsed.name})) (missingEntry ownerLabel entry)
        else
          [
            "${ownerLabel} depends_on entry ${builtins.toJSON entry} references unknown resource type ${parsed.type}"
          ];

      ownerViolations =
        ownerLabel: resource:
        if !builtins.isAttrs resource then
          [ ]
        else
          let
            entries = resource.depends_on or [ ];
            entryList = if builtins.isList entries then entries else [ entries ];
          in
          lib.concatMap (entryViolations ownerLabel) entryList;
    in
    lib.concatLists (
      lib.mapAttrsToList (key: resource: ownerViolations "incus_instance.${key}" resource) instances
    )
    ++ lib.concatLists (
      lib.mapAttrsToList (
        key: resource: ownerViolations "incus_storage_volume.${key}" resource
      ) storageVolumes
    );

  profileViolations =
    {
      instances ? { },
      workloads ? { },
      hosts ? platform.hosts,
      ...
    }:
    lib.concatLists (
      lib.mapAttrsToList (
        name: workload:
        let
          remote = workload.remote or "tiny1";
          project = workload.project or "lab-default";
          profile = workload.profile or null;
          host = hosts.${remote} or null;
          hostProject = if host == null then null else host.projects.${project} or null;
          allowedProfiles = if hostProject == null then [ ] else hostProject.profiles;
          instance = instances.${name} or null;
          generatedProfiles = if builtins.isAttrs instance then instance.profiles or null else null;
          nullViolations =
            lib.optional (profile == null && hostProject != null && !(builtins.elem "default" allowedProfiles))
              ''workloads.${name} omits profile, but platform.hosts.${remote}.projects.${project}.profiles does not list "default"; set workloads.${name}.profile to one of ${lib.concatStringsSep ", " allowedProfiles}'';
          generatedViolations =
            if instance == null then
              [ ]
            else if profile == null then
              lib.optional (generatedProfiles != null)
                "incus_instance.${name} must not set profiles when workloads.${name}.profile is null, got ${builtins.toJSON generatedProfiles}"
            else
              lib.optional (generatedProfiles != [ profile ])
                "incus_instance.${name} profiles ${builtins.toJSON generatedProfiles} must match workloads.${name}.profile ${builtins.toJSON profile}";
        in
        nullViolations ++ generatedViolations
      ) workloads
    );

  ociContractViolations =
    args@{
      workloads ? { },
      ...
    }:
    let
      upgradeTiers = args.upgradeTiers or (projectMod.upgradeTiers { inherit workloads; });
      tierMembers = lib.concatLists (lib.attrValues upgradeTiers);
    in
    lib.concatLists (
      lib.mapAttrsToList (
        name: workload:
        let
          isClosure = contract.isClosure workload;
          oci = workload.oci or null;
          image = if oci == null then null else oci.image or null;
        in
        lib.optional (!isClosure && builtins.elem name tierMembers)
          "workloads.${name} runtime oci must not appear in upgradeTiers; OCI workloads activate at apply time"
        ++
          lib.optional (!isClosure && builtins.isString image && lib.hasInfix ":latest" image)
            "workloads.${name} oci.image ${builtins.toJSON image} must not use the :latest tag; pin a version tag or digest only"
        ++ lib.optional (
          !isClosure && builtins.isString image && !(ociImageReferencePinned image)
        ) "workloads.${name} oci.image ${builtins.toJSON image} must be pinned by tag or digest"
      ) workloads
    );

  ociToolsViolations =
    {
      instances ? { },
      storageVolumes ? { },
      sopsKeyPath ? platform.sopsKeyPath,
      ...
    }:
    let
      instanceViolations =
        instanceName: instance:
        if !builtins.isAttrs instance then
          [ ]
        else
          let
            instanceConfig = instanceConfigOf instance;
            entrypoint = instanceConfig."oci.entrypoint" or null;
            keyFile = instanceConfig.${sopsKeyFileKey} or null;
            runsSops = builtins.isString entrypoint && lib.hasInfix sopsEntrypointMarker entrypoint;
            toolsDevices = builtins.filter (
              device:
              builtins.isAttrs device
              && (device.type or null) == "disk"
              && builtins.isAttrs (device.properties or null)
              && (device.properties.source or null) == ociToolsVolume
            ) (deviceListOf instance);
            instanceRemote = instance.remote or "tiny1";
            instanceProject = instance.project or "lab-default";
            deviceName = device: if builtins.isString (device.name or null) then device.name else "<unnamed>";
            readonlyViolations = lib.concatMap (
              device:
              lib.optional ((device.properties.readonly or null) != "true")
                ''incus_instance.${instanceName} device "${deviceName device}" must mount ${ociToolsVolume} read-only (readonly = "true")''
            ) toolsDevices;
            placementViolations =
              lib.optional
                (toolsDevices != [ ] && (instanceRemote != ociToolsRemote || instanceProject != ociToolsProject))
                "incus_instance.${instanceName} in ${instanceRemote}/${instanceProject} must not mount ${ociToolsVolume}; only workloads in ${ociToolsRemote}/${ociToolsProject} may use it";
            declaredVolumeViolations =
              lib.optional (toolsDevices != [ ] && !(storageVolumes ? ${ociToolsVolume}))
                "incus_instance.${instanceName} mounts ${ociToolsVolume}, which must be declared as resource.incus_storage_volume.${ociToolsVolume}";
            entrypointViolations =
              lib.optional (runsSops && toolsDevices == [ ])
                "incus_instance.${instanceName} runs ${sopsEntrypointMarker} in oci.entrypoint but does not mount the ${ociToolsVolume} volume";
            keyPathViolations = lib.optional (
              (runsSops && keyFile != sopsKeyPath) || (keyFile != null && keyFile != sopsKeyPath)
            ) ''incus_instance.${instanceName} must set config."${sopsKeyFileKey}" to ${sopsKeyPath}'';
          in
          readonlyViolations
          ++ placementViolations
          ++ declaredVolumeViolations
          ++ entrypointViolations
          ++ keyPathViolations;

      volumeViolations =
        key: volume:
        if key != ociToolsVolume || !builtins.isAttrs volume then
          [ ]
        else
          lib.optional (
            (volume.remote or null) != ociToolsRemote || (volume.project or null) != ociToolsProject
          ) "incus_storage_volume.${key} must be declared in ${ociToolsRemote}/${ociToolsProject}";
    in
    lib.concatLists (lib.mapAttrsToList instanceViolations instances)
    ++ lib.concatLists (lib.mapAttrsToList volumeViolations storageVolumes);

  allViolations =
    {
      instances ? { },
      workloads ? { },
      storageVolumes ? { },
      images ? platformBaseImages,
      workloadMetadata ? null,
      inlineRoutes ? platform.inlineRoutes,
      baseTargets ? platform.baseTargets,
      hosts ? platform.hosts,
      upgradeTiers ? null,
      ...
    }:
    unixCharViolations { inherit instances; }
    ++ proxyViolations { inherit instances workloads; }
    ++ routeViolations (
      {
        inherit workloads instances inlineRoutes;
      }
      // lib.optionalAttrs (workloadMetadata != null) { inherit workloadMetadata; }
    )
    ++ baseViolations { inherit baseTargets; }
    ++ imageTagViolations { inherit instances; }
    ++ imageLifecycleViolations { inherit instances workloads; }
    ++ imageAliasViolations { inherit instances workloads; }
    ++ baseTargetViolations { inherit workloads baseTargets; }
    ++ volumeGuardViolations { inherit storageVolumes; }
    ++ volumeAttachmentViolations { inherit instances storageVolumes; }
    ++ identityAllowlistViolations { inherit instances storageVolumes; }
    ++ contractViolations { inherit workloads hosts; }
    ++ instanceDeclarationViolations { inherit instances workloads; }
    ++ volumeDeclarationViolations { inherit instances storageVolumes hosts; }
    ++ dependsOnViolations { inherit instances storageVolumes images; }
    ++ profileViolations { inherit instances workloads hosts; }
    ++ ociContractViolations (
      { inherit workloads; } // lib.optionalAttrs (upgradeTiers != null) { inherit upgradeTiers; }
    )
    ++ ociToolsViolations { inherit instances storageVolumes; };
in
{
  inherit
    parseProxyEndpoint
    portType
    unixCharViolations
    proxyViolations
    routeViolations
    baseViolations
    imageLifecycleViolations
    imageAliasViolations
    imageTagViolations
    baseTargetViolations
    contractViolations
    volumeGuardViolations
    volumeAttachmentViolations
    identityAllowlistViolations
    instanceDeclarationViolations
    volumeDeclarationViolations
    dependsOnViolations
    profileViolations
    ociContractViolations
    ociToolsViolations
    allViolations
    ;
}
