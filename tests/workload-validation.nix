{
  lib,
  pkgs,
  inputs,
  terranix,
}:
let
  platform = import ../platform.nix;
  validate = import ../workloads/validate.nix { inherit lib; };

  inherit (validate)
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
    volumeGuardViolations
    volumeAttachmentViolations
    identityAllowlistViolations
    allViolations
    ;

  expectEqual =
    label: actual: expected:
    lib.optional (
      actual != expected
    ) "${label}: expected ${builtins.toJSON expected}, got ${builtins.toJSON actual}";

  expectNoViolations =
    label: actual:
    lib.optional (actual != [ ]) "${label}: expected no violations, got ${builtins.toJSON actual}";

  expectViolations =
    label: needles: actual:
    lib.optional
      (needles == [ ] || !builtins.all (needle: lib.any (m: lib.hasInfix needle m) actual) needles)
      "${label}: expected violations matching ${builtins.toJSON needles}, got ${builtins.toJSON actual}";

  evalPorts =
    defs:
    (lib.evalModules {
      modules = [
        {
          options.ports = lib.mkOption { type = lib.types.listOf portType; };
          config.ports = defs;
        }
      ];
    }).config.ports;

  badProtoPorts = builtins.tryEval (
    builtins.deepSeq (evalPorts [
      {
        port = 8080;
        protocol = "sctp";
      }
    ]) true
  );
  badRangePorts = builtins.tryEval (builtins.deepSeq (evalPorts [ { port = 70000; } ]) true);

  proxyDevice = properties: {
    name = "proxy0";
    type = "proxy";
    inherit properties;
  };

  instanceWithDevice = device: {
    remote = "tiny1";
    project = "lab-default";
    device = [ device ];
  };

  proxyFixture =
    device: extra:
    proxyViolations (
      {
        instances = {
          web = instanceWithDevice device;
        };
        nixosImages = {
          web = {
            ports = [
              {
                port = 8080;
                protocol = "tcp";
              }
              {
                port = 5353;
                protocol = "udp";
              }
            ];
          };
        };
        workloadPorts = { };
      }
      // extra
    );

  kfdDevice = properties: {
    name = "kfd";
    type = "unix-char";
    inherit properties;
  };

  routeFixture =
    {
      instances,
      workloadRoutes,
      workloadMetadata,
      inlineRoutes ? [ ],
    }:
    routeViolations {
      inherit
        instances
        workloadRoutes
        workloadMetadata
        inlineRoutes
        ;
    };

  baseTargetsSample = [
    {
      remote = "tiny1";
      project = "lab-default";
      kind = "container";
    }
    {
      remote = "starship";
      project = "lab-ai";
      kind = "container";
    }
  ];

  instancesWithRawIdmap = name: project: rawIdmap: {
    ${name} = {
      remote = "tiny1";
      inherit project;
      config."raw.idmap" = rawIdmap;
    };
  };

  identityFixture =
    {
      instances ? { },
      storageVolumes ? { },
    }:
    identityAllowlistViolations { inherit instances storageVolumes; };

  binderyVolume = initial: {
    "bindery-config" = {
      name = "bindery-config";
      lifecycle.prevent_destroy = true;
      config = initial;
    };
  };

  binderyInstanceWithVolume = {
    bindery = {
      remote = "tiny1";
      project = "lab-default";
      device = [
        {
          name = "config";
          type = "disk";
          properties = {
            pool = "default";
            source = "bindery-config";
            path = "/config";
          };
        }
      ];
    };
  };

  kitchenSink = {
    instances = {
      "bad-kfd" = {
        remote = "starship";
        project = "lab-ai";
        image = "nixos/base/container";
        device = [
          {
            name = "kfd";
            type = "unix-char";
            properties = {
              source = "/dev/sda";
              path = "/dev/sda";
            };
          }
          {
            name = "proxy0";
            type = "proxy";
            properties = {
              listen = "tcp:0.0.0.0:59999";
              connect = "unix:/tmp/connect.sock";
              bind = "instance";
            };
          }
        ];
      };
      "oci-latest" = {
        remote = "tiny1";
        project = "lab-default";
        image = "oci-docker:example.invalid/app:latest";
        lifecycle.ignore_changes = [ "image" ];
        config."oci.uid" = "0";
      };
      "gen-bad" = {
        remote = "tiny1";
        project = "no-such-project";
        image = "nixos/base/virtual-machine";
      };
      "route-peer" = {
        remote = "tiny1";
        project = "lab-default";
        image = "oci-docker:example.invalid/pinned:1.0";
      };
    };
    nixosImages = {
      "gen-bad" = {
        kind = "container";
        remote = "tiny1";
        project = "no-such-project";
      };
    };
    workloadPorts = { };
    workloadRoutes = {
      "orphan-workload".app.port = 8080;
    };
    storageVolumes = {
      "unguarded-vol" = {
        name = "unguarded-vol";
      };
    };
    workloadMetadata = {
      "route-a" = {
        remote = "tiny1";
        routes.dup-label = { };
      };
      "route-b" = {
        remote = "tiny1";
        routes.dup-label = { };
      };
    };
    inlineRoutes = [ ];
    baseTargets = [
      {
        remote = "tiny1";
        project = "lab-default";
        kind = "container";
      }
      {
        remote = "tiny1";
        project = "lab-default";
        kind = "container";
      }
    ];
  };

  validatorChecks = [
    (expectEqual "parseProxyEndpoint tcp single" (parseProxyEndpoint "tcp:0.0.0.0:8080") {
      scheme = "tcp";
      ports = [ 8080 ];
    })
    (expectEqual "parseProxyEndpoint udp multi" (parseProxyEndpoint "udp:10.0.0.2:53,5353") {
      scheme = "udp";
      ports = [
        53
        5353
      ];
    })
    (expectEqual "parseProxyEndpoint port bounds" (parseProxyEndpoint "tcp:127.0.0.1:1,65535") {
      scheme = "tcp";
      ports = [
        1
        65535
      ];
    })
    (expectEqual "parseProxyEndpoint rejects wrong scheme" (parseProxyEndpoint "http:0.0.0.0:8080")
      null
    )
    (expectEqual "parseProxyEndpoint rejects port 0" (parseProxyEndpoint "tcp:0.0.0.0:0") null)
    (expectEqual "parseProxyEndpoint rejects port 65536" (parseProxyEndpoint "udp:0.0.0.0:65536") null)
    (expectEqual "parseProxyEndpoint rejects bad port in list" (parseProxyEndpoint "tcp:0.0.0.0:80,0")
      null
    )
    (expectEqual "parseProxyEndpoint rejects empty list token" (parseProxyEndpoint "tcp:0.0.0.0:80,,81")
      null
    )
    (expectEqual "parseProxyEndpoint rejects dash range" (parseProxyEndpoint "tcp:0.0.0.0:80-90") null)
    (expectEqual "parseProxyEndpoint rejects unix socket" (parseProxyEndpoint "unix:/run/proxy.sock")
      null
    )
    (expectEqual "parseProxyEndpoint rejects non-string" (parseProxyEndpoint 8080) null)

    (expectEqual "portType applies defaults" (evalPorts [ { port = 8080; } ]) [
      {
        port = 8080;
        protocol = "tcp";
        interfaces = [ ];
      }
    ])
    (expectEqual "portType preserves udp and interfaces"
      (evalPorts [
        {
          port = 53;
          protocol = "udp";
          interfaces = [ "lo" ];
        }
      ])
      [
        {
          port = 53;
          protocol = "udp";
          interfaces = [ "lo" ];
        }
      ]
    )
    (expectEqual "portType rejects invalid protocol" badProtoPorts.success false)
    (expectEqual "portType rejects invalid port number" badRangePorts.success false)

    (expectNoViolations "proxy valid tcp endpoint" (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "tcp:127.0.0.1:8080";
        bind = "host";
      }) { }
    ))
    (expectNoViolations "proxy valid udp endpoint" (
      proxyFixture (proxyDevice {
        listen = "udp:0.0.0.0:5353";
        connect = "udp:127.0.0.1:5353";
      }) { }
    ))
    (expectNoViolations "proxy connect to undeclared upstream port allowed" (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "tcp:10.0.0.9:9443";
      }) { }
    ))
    (expectNoViolations "proxy workloadPorts declare OCI listener" (
      proxyFixture
        (proxyDevice {
          listen = "tcp:0.0.0.0:9090";
          connect = "tcp:127.0.0.1:9090";
        })
        {
          workloadPorts = {
            web = [ { port = 9090; } ];
          };
        }
    ))
    (expectViolations "proxy bind=instance rejected" [ ''proxy bind must be "host", got "instance"'' ] (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "tcp:127.0.0.1:8080";
        bind = "instance";
      }) { }
    ))
    (expectViolations "proxy bind other value rejected" [ ''proxy bind must be "host", got "other"'' ] (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "tcp:127.0.0.1:8080";
        bind = "other";
      }) { }
    ))
    (expectViolations "proxy unix listen rejected" [ "proxy listen uses forbidden unix:" ] (
      proxyFixture (proxyDevice {
        listen = "unix:/run/listen.sock";
        connect = "tcp:127.0.0.1:8080";
      }) { }
    ))
    (expectViolations "proxy unix connect rejected" [ "proxy connect uses forbidden unix:" ] (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "unix:/run/connect.sock";
      }) { }
    ))
    (expectViolations "proxy malformed listen scheme rejected" [ "proxy listen endpoint" ] (
      proxyFixture (proxyDevice {
        listen = "http:0.0.0.0:8080";
        connect = "tcp:127.0.0.1:8080";
      }) { }
    ))
    (expectViolations "proxy out of range connect rejected" [ "proxy connect endpoint" ] (
      proxyFixture (proxyDevice {
        listen = "tcp:0.0.0.0:8080";
        connect = "tcp:127.0.0.1:70000";
      }) { }
    ))
    (expectViolations "proxy missing listen rejected" [ "proxy listen is missing" ] (
      proxyFixture (proxyDevice { connect = "tcp:127.0.0.1:8080"; }) { }
    ))
    (expectViolations "proxy missing connect rejected" [ "proxy connect is missing" ] (
      proxyFixture (proxyDevice { listen = "tcp:0.0.0.0:8080"; }) { }
    ))
    (expectViolations "proxy non-string endpoint rejected"
      [ "proxy listen must be a string endpoint, got int" ]
      (
        proxyFixture (proxyDevice {
          listen = 8080;
          connect = "tcp:127.0.0.1:8080";
        }) { }
      )
    )
    (expectViolations "proxy undeclared listen port rejected"
      [ "proxy listen port tcp/9090 is not declared in nixosImages.web.ports" ]
      (
        proxyFixture (proxyDevice {
          listen = "tcp:0.0.0.0:9090";
          connect = "tcp:127.0.0.1:8080";
        }) { }
      )
    )
    (expectViolations "proxy undeclared listen protocol rejected"
      [ "proxy listen port udp/8080 is not declared" ]
      (
        proxyFixture (proxyDevice {
          listen = "udp:0.0.0.0:8080";
          connect = "udp:127.0.0.1:8080";
        }) { }
      )
    )
    (expectViolations "proxy tcp on udp-only port rejected"
      [ "proxy listen port tcp/5353 is not declared" ]
      (
        proxyFixture (proxyDevice {
          listen = "tcp:0.0.0.0:5353";
          connect = "tcp:127.0.0.1:5353";
        }) { }
      )
    )

    (expectNoViolations "lab-ai /dev/kfd unix-char allowed" (unixCharViolations {
      instances = {
        "ok-kfd" = {
          project = "lab-ai";
          device = [
            (kfdDevice {
              source = "/dev/kfd";
              path = "/dev/kfd";
            })
          ];
        };
      };
    }))
    (expectNoViolations "lab-ai /dev/kfd via path fallback allowed" (unixCharViolations {
      instances = {
        "ok-kfd-path" = {
          project = "lab-ai";
          device = [
            (kfdDevice { path = "/dev/kfd"; })
          ];
        };
      };
    }))
    (expectViolations "lab-ai non-kfd unix-char rejected"
      [ "lab-ai instance bad-kfd unix-char device kfd must be /dev/kfd" ]
      (unixCharViolations {
        instances = {
          "bad-kfd" = {
            project = "lab-ai";
            device = [
              (kfdDevice {
                source = "/dev/dri/renderD128";
                path = "/dev/dri/renderD128";
              })
            ];
          };
        };
      })
    )
    (expectViolations "lab-ai /dev/kfd with explicit major rejected"
      [ "unix-char device kfd must be /dev/kfd" ]
      (unixCharViolations {
        instances = {
          "major-kfd" = {
            project = "lab-ai";
            device = [
              (kfdDevice {
                source = "/dev/kfd";
                path = "/dev/kfd";
                major = 226;
              })
            ];
          };
        };
      })
    )
    (expectNoViolations "unix-char outside lab-ai not restricted by lab-ai rule" (unixCharViolations {
      instances = {
        "gpu-box" = {
          project = "lab-gpu";
          device = [
            (kfdDevice {
              source = "/dev/dri/renderD128";
              path = "/dev/dri/renderD128";
            })
          ];
        };
      };
    }))

    (expectNoViolations "routes distinct and cross-remote labels allowed" (routeFixture {
      instances = {
        a = { };
        b = { };
      };
      workloadRoutes = {
        a.app.port = 8080;
        b.app.port = 8080;
      };
      workloadMetadata = {
        a = {
          remote = "tiny1";
          routes.app = { };
        };
        b = {
          remote = "starship";
          routes.app = { };
        };
      };
    }))
    (expectViolations "routes duplicate label on same remote rejected"
      [ "duplicate Caddy route label 'app' on remote 'tiny1'" ]
      (routeFixture {
        instances = {
          a = { };
          b = { };
        };
        workloadRoutes = {
          a.app.port = 8080;
          b.app.port = 8081;
        };
        workloadMetadata = {
          a = {
            remote = "tiny1";
            routes.app = { };
          };
          b = {
            remote = "tiny1";
            routes.app = { };
          };
        };
      })
    )
    (expectViolations "routes duplicate against inline Caddy rejected"
      [ "duplicate Caddy route label 'inline-dup' on remote 'tiny1'" "inline Caddy" ]
      (routeFixture {
        instances.a = { };
        workloadRoutes.a.inline-dup.port = 8080;
        workloadMetadata.a = {
          remote = "tiny1";
          routes.inline-dup = { };
        };
        inlineRoutes = [
          {
            remote = "tiny1";
            label = "inline-dup";
          }
        ];
      })
    )
    (expectViolations "routes orphan workloadRoutes rejected"
      [ "workloadRoutes.ghost does not match any resource.incus_instance" ]
      (routeFixture {
        instances = { };
        workloadRoutes.ghost.app.port = 8080;
        workloadMetadata = { };
      })
    )

    (expectNoViolations "base labels distinct allowed" (baseViolations {
      baseTargets = baseTargetsSample;
    }))
    (expectViolations "base label duplicates rejected"
      [ "duplicate base image resource label 'base-container-tiny1-lab-default'" ]
      (baseViolations {
        baseTargets = baseTargetsSample ++ [ (builtins.head baseTargetsSample) ];
      })
    )
    (expectNoViolations "baseTargetViolations valid target" (baseTargetViolations {
      nixosImages.web = {
        remote = "tiny1";
        project = "lab-default";
        kind = "container";
      };
      baseTargets = baseTargetsSample;
    }))
    (expectViolations "baseTargetViolations unknown target rejected"
      [ "nixosImages.web targets tiny1/lab-missing/container" ]
      (baseTargetViolations {
        nixosImages.web = {
          remote = "tiny1";
          project = "lab-missing";
          kind = "container";
        };
        baseTargets = baseTargetsSample;
      })
    )

    (expectNoViolations "imageLifecycle generated with image ignore allowed" (imageLifecycleViolations {
      nixosImages.gen = {
        kind = "container";
      };
      instances.gen = {
        image = "nixos/base/container";
        lifecycle.ignore_changes = [ "image" ];
      };
    }))
    (expectNoViolations "imageLifecycle OCI without image ignore allowed" (imageLifecycleViolations {
      nixosImages = { };
      instances.oci-app.image = "oci-docker:example.invalid/pinned:1.0";
    }))
    (expectViolations "imageLifecycle generated missing image ignore rejected"
      [ ''generated NixOS instance gen must list "image" in lifecycle.ignore_changes'' ]
      (imageLifecycleViolations {
        nixosImages.gen = {
          kind = "container";
        };
        instances.gen = {
          image = "nixos/base/container";
          lifecycle.ignore_changes = [ "user_data" ];
        };
      })
    )
    (expectViolations "imageLifecycle generated non-list ignore_changes rejected"
      [ ''generated NixOS instance gen must list "image" in lifecycle.ignore_changes'' ]
      (imageLifecycleViolations {
        nixosImages.gen = {
          kind = "container";
        };
        instances.gen.lifecycle.ignore_changes = "image";
      })
    )
    (expectViolations "imageLifecycle OCI with image ignore rejected"
      [ "instance oci-app is not a generated NixOS instance and must not list" ]
      (imageLifecycleViolations {
        nixosImages = { };
        instances.oci-app = {
          image = "oci-docker:example.invalid/pinned:1.0";
          lifecycle.ignore_changes = [ "image" ];
        };
      })
    )

    (expectNoViolations "imageTag pinned tag and digest allowed" (imageTagViolations {
      instances = {
        a.image = "oci-github:vavallee/bindery:v1.57.0@sha256:6f07142bec247e27bcbfb764e3f10068f13ba80a879791e3119550e062fd247a";
        b.image = "oci-docker:library/caddy:2.10.0";
        c = { };
      };
    }))
    (expectViolations "imageTag :latest rejected" [ "must not use the :latest tag" ]
      (imageTagViolations {
        instances.oci-app.image = "oci-docker:example.invalid/app:latest";
      })
    )

    (expectNoViolations "imageAlias matching base alias allowed" (imageAliasViolations {
      nixosImages.web = {
        kind = "container";
      };
      instances.web.image = "nixos/base/container";
    }))
    (expectViolations "imageAlias wrong alias rejected"
      [ ''generated NixOS instance web must use image "nixos/base/container"'' ]
      (imageAliasViolations {
        nixosImages.web = {
          kind = "container";
        };
        instances.web.image = "nixos/base/virtual-machine";
      })
    )

    (expectNoViolations "volume guarded and attached by explicit name allowed" (
      (volumeGuardViolations {
        storageVolumes = {
          vol-key = {
            name = "real-name";
            lifecycle.prevent_destroy = true;
          };
        };
      })
      ++ (volumeAttachmentViolations {
        storageVolumes = {
          vol-key = {
            name = "real-name";
            lifecycle.prevent_destroy = true;
          };
        };
        instances.app.device = [
          {
            type = "disk";
            properties.source = "real-name";
          }
        ];
      })
    ))
    (expectNoViolations "volume attached by key when name omitted allowed" (volumeAttachmentViolations {
      storageVolumes.vol-key.lifecycle.prevent_destroy = true;
      instances.app.device = [
        {
          type = "disk";
          properties.source = "vol-key";
        }
      ];
    }))
    (expectViolations "volume guard missing prevent_destroy rejected"
      [ "incus_storage_volume.data must set lifecycle.prevent_destroy = true" ]
      (volumeGuardViolations {
        storageVolumes.data = { };
      })
    )
    (expectViolations "volume guard prevent_destroy false rejected"
      [ "incus_storage_volume.data must set lifecycle.prevent_destroy = true" ]
      (volumeGuardViolations {
        storageVolumes.data.lifecycle.prevent_destroy = false;
      })
    )
    (expectViolations "volume unattached rejected"
      [ "incus_storage_volume.data is not attached to any incus_instance" ]
      (volumeAttachmentViolations {
        storageVolumes.data.lifecycle.prevent_destroy = true;
        instances.app.device = [
          {
            type = "proxy";
            properties.source = "data";
          }
        ];
      })
    )

    (expectNoViolations "identity bindery allowed raw.idmap" (identityFixture {
      instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999 999\ngid 13000 13000";
    }))
    (expectNoViolations "identity immich both 999 999 allowed in lab-gpu" (identityFixture {
      instances.immich = {
        remote = "tiny1";
        project = "lab-gpu";
        config."raw.idmap" = "both 999 999";
      };
    }))
    (expectViolations "identity raw.idmap host and container 0 rejected"
      [
        "maps host id 0"
        "maps container id 0"
      ]
      (identityFixture {
        instances = instancesWithRawIdmap "immich" "lab-gpu" "both 0 0";
      })
    )
    (expectViolations "identity raw.idmap outside project uid allowlist rejected"
      [ "restricted.idmap.uid" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 1000 999";
      })
    )
    (expectViolations "identity both uid half outside uid allowlist rejected" [ "restricted.idmap.uid" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "both 13000 13000";
      })
    )
    (expectViolations "identity both gid half outside gid allowlist rejected" [ "restricted.idmap.gid" ]
      (identityFixture {
        instances.immich = {
          remote = "tiny1";
          project = "lab-default";
          config."raw.idmap" = "both 999 999";
        };
      })
    )
    (expectViolations "identity mapping not pinned for workload rejected" [ "not allowed for workload" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 274 999";
      })
    )
    (expectViolations "identity raw.idmap malformed line rejected" [ "invalid line" ] (identityFixture {
      instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999";
    }))
    (expectViolations "identity raw.idmap without host policy rejected"
      [ "has no host-owned restricted.idmap allowlist" ]
      (identityFixture {
        instances = {
          "starship-idmap" = {
            remote = "starship";
            project = "lab-default";
            config."raw.idmap" = "uid 999 999";
          };
        };
      })
    )
    (expectViolations "identity oci.uid zero and unlisted rejected" [ "oci.uid" ] (identityFixture {
      instances = {
        "immich-kiosk" = {
          project = "lab-default";
          config."oci.uid" = "0";
        };
      };
    }))
    (expectViolations "identity oci.uid borrowed from other workload rejected" [ "bindery oci.uid 998" ]
      (identityFixture {
        instances = {
          bindery = {
            project = "lab-default";
            config."oci.uid" = "998";
          };
        };
      })
    )
    (expectNoViolations "identity volume initial ids allowed for attached workload" (identityFixture {
      instances = binderyInstanceWithVolume;
      storageVolumes = binderyVolume {
        "initial.uid" = "999";
        "initial.gid" = "13000";
      };
    }))
    (expectViolations "identity volume initial.uid zero rejected" [ "initial.uid" ] (identityFixture {
      instances = binderyInstanceWithVolume;
      storageVolumes = binderyVolume { "initial.uid" = "0"; };
    }))
    (expectViolations "identity volume initial.gid disallowed rejected" [ "initial.gid" ]
      (identityFixture {
        instances = binderyInstanceWithVolume;
        storageVolumes = binderyVolume { "initial.gid" = "65532"; };
      })
    )
    (expectViolations "identity volume initial.uid on unattached volume rejected"
      [ "initial.uid" "attached workload(s)" ]
      (identityFixture {
        storageVolumes = binderyVolume { "initial.uid" = "999"; };
      })
    )

    (expectEqual "allViolations empty input" (allViolations { }) [ ])
    (expectEqual "allViolations composes every named validator in order" (allViolations kitchenSink) (
      unixCharViolations kitchenSink
      ++ proxyViolations kitchenSink
      ++ routeViolations kitchenSink
      ++ baseViolations kitchenSink
      ++ imageTagViolations kitchenSink
      ++ imageLifecycleViolations kitchenSink
      ++ imageAliasViolations kitchenSink
      ++ baseTargetViolations kitchenSink
      ++ volumeGuardViolations kitchenSink
      ++ volumeAttachmentViolations kitchenSink
      ++ identityAllowlistViolations kitchenSink
    ))
    (expectEqual "allViolations fixture hits unixCharViolations" (
      unixCharViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits proxyViolations" (proxyViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits routeViolations" (routeViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits baseViolations" (baseViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits imageTagViolations" (
      imageTagViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits imageLifecycleViolations" (
      imageLifecycleViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits imageAliasViolations" (
      imageAliasViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits baseTargetViolations" (
      baseTargetViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits volumeGuardViolations" (
      volumeGuardViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits volumeAttachmentViolations" (
      volumeAttachmentViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits identityAllowlistViolations" (
      identityAllowlistViolations kitchenSink != [ ]
    ) true)
  ];

  evaluate =
    extraModules:
    terranix.lib.evalTerranixConfiguration {
      inherit pkgs;
      modules = [ ../workloads/config.nix ] ++ extraModules;
      extraArgs = { inherit inputs lib; };
    };

  baseline = evaluate [ ];
  baselineMeta = baseline._meta;
  aiSystemConfig = baselineMeta.incusUnits.ai.system.config;

  integrationFailureChecks =
    label: module: needles:
    let
      evaluated = evaluate [ module ];
      failed = builtins.filter (a: !a.assertion) evaluated.assertions;
      messages = map (a: a.message) failed;
      cfgEval = builtins.tryEval (builtins.deepSeq evaluated.config true);
      metaEval = builtins.tryEval (builtins.deepSeq evaluated._meta.upgradeTiers true);
    in
    expectViolations "${label} failed assertions" needles messages
    ++ expectEqual "${label} fails OpenTofu config evaluation" cfgEval.success false
    ++ expectEqual "${label} fails _meta evaluation" metaEval.success false;

  integrationChecks =
    (expectEqual "production config.nix has no failing assertions" (builtins.filter (
      a: !a.assertion
    ) baseline.assertions) [ ])
    ++ (expectEqual "production _meta.upgradeTiers keys" (builtins.attrNames baselineMeta.upgradeTiers)
      (builtins.attrNames (lib.genAttrs platform.tiers (_: null)))
    )
    ++ (expectEqual "production _meta.incusBaseImageResources non-empty" (
      baselineMeta.incusBaseImageResources != { }
    ) true)
    ++ (expectEqual "workload ai NixOS assertions pass" (builtins.filter (
      a: !a.assertion
    ) aiSystemConfig.assertions) [ ])
    ++ (expectEqual "workload ai disables sshd" aiSystemConfig.services.openssh.enable false)
    ++ (expectEqual "workload ai enables nix" aiSystemConfig.nix.enable true)
    ++ (expectEqual "workload ai enables system switch" aiSystemConfig.system.switch.enable true)
    ++ (expectEqual "workload ai disables installer tools" aiSystemConfig.system.disableInstallerTools
      true
    )
    ++ (expectEqual "workload ai disables nixos-rebuild"
      aiSystemConfig.system.tools.nixos-rebuild.enable
      false
    )
    ++ (expectEqual "workload ai sets healthcheck command" (
      aiSystemConfig.system.healthcheck.command != null
    ) true)
    ++ (expectEqual "workload ai does not open port 22"
      (builtins.elem 22 aiSystemConfig.networking.firewall.allowedTCPPorts)
      false
    )
    ++ (expectEqual "workload ai sops keyFile path" aiSystemConfig.sops.age.keyFile
      platform.sopsKeyPath
    )
    ++
      integrationFailureChecks "proxy invalid integration"
        {
          workloadPorts."validation-proxy" = [
            {
              port = 12345;
              protocol = "tcp";
            }
          ];
          resource.incus_instance."validation-proxy" = {
            name = "validation-proxy";
            remote = "tiny1";
            project = "lab-default";
            type = "container";
            image = "nixos/base/container";
            device = [
              {
                name = "web";
                type = "proxy";
                properties = {
                  listen = "tcp:0.0.0.0:59991";
                  connect = "tcp:127.0.0.1:59991";
                  bind = "instance";
                };
              }
              {
                name = "declared";
                type = "proxy";
                properties = {
                  listen = "tcp:0.0.0.0:12345";
                  connect = "tcp:127.0.0.1:12345";
                  bind = "host";
                };
              }
            ];
          };
        }
        [
          ''incus_instance.validation-proxy device "web": proxy bind must be "host", got "instance"''
          "proxy listen port tcp/59991 is not declared"
        ]
    ++ integrationFailureChecks "unix-char invalid integration" {
      resource.incus_instance."validation-kfd" = {
        name = "validation-kfd";
        remote = "starship";
        project = "lab-ai";
        type = "container";
        image = "nixos/base/container";
        device = [
          {
            name = "kfd";
            type = "unix-char";
            properties = {
              source = "/dev/dri/renderD128";
              path = "/dev/dri/renderD128";
            };
          }
        ];
      };
    } [ "lab-ai instance validation-kfd unix-char device kfd must be /dev/kfd" ]
    ++
      integrationFailureChecks "latest tag invalid integration"
        {
          resource.incus_instance."validation-latest" = {
            name = "validation-latest";
            remote = "tiny1";
            project = "lab-default";
            type = "container";
            image = "oci-docker:example.invalid/tool:latest";
          };
        }
        [
          ''incus_instance.validation-latest image "oci-docker:example.invalid/tool:latest" must not use the :latest tag''
        ];

  extraIntegrationAssertions =
    let
      evaluated = evaluate [
        {
          workloadPorts."validation-ports-only" = [
            {
              port = 12346;
              protocol = "tcp";
            }
          ];
          resource.incus_instance."validation-ports-only" = {
            name = "validation-ports-only";
            remote = "tiny1";
            project = "lab-default";
            type = "container";
            image = "oci-docker:example.invalid/pinned:2.0";
            device = [
              {
                name = "declared";
                type = "proxy";
                properties = {
                  listen = "tcp:0.0.0.0:12346";
                  connect = "tcp:127.0.0.1:12346";
                  bind = "host";
                };
              }
            ];
          };
        }
      ];
      proxyMessages = lib.filter (m: lib.hasInfix "incus_instance.validation-ports-only" m) (
        map (a: a.message) (builtins.filter (a: !a.assertion) evaluated.assertions)
      );
    in
    expectEqual "workloadPorts option declares proxy listen ports through config.nix" proxyMessages [ ];

  failures = (lib.concatLists validatorChecks) ++ integrationChecks ++ extraIntegrationAssertions;
in
if failures != [ ] then
  throw "workload-validation: ${lib.concatStringsSep "; " failures}"
else
  pkgs.runCommand "workload-validation-test" { } ''
    touch $out
  ''
