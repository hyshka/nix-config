{
  lib,
  pkgs,
  inputs,
  terranix,
}:
let
  platform = import ../platform.nix;
  validate = import ../workloads/validation.nix { inherit lib; };
  projectMod = import ../workloads/project.nix { inherit lib; };

  inherit (validate)
    parseProxyEndpoint
    portType
    unixCharViolations
    proxyViolations
    routeViolations
    baseViolations
    platformResourceViolations
    imageLifecycleViolations
    imageAliasViolations
    imageTagViolations
    baseTargetViolations
    contractViolations
    volumeGuardViolations
    volumeShiftedViolations
    volumeAttachmentViolations
    sharedVolumeReadonlyViolations
    identityAllowlistViolations
    instanceDeclarationViolations
    volumeDeclarationViolations
    dependsOnViolations
    profileViolations
    ociContractViolations
    ociToolsViolations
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
        workloads = {
          web = {
            runtime = "nixos-container";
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
      workloads ? { },
      workloadMetadata ? null,
      inlineRoutes ? [ ],
      instances ? { },
    }:
    routeViolations (
      {
        inherit workloads inlineRoutes instances;
      }
      // lib.optionalAttrs (workloadMetadata != null) { inherit workloadMetadata; }
    );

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

  identityAccountConfig =
    name:
    if name == "bindery" then
      {
        "oci.uid" = "999";
        "oci.gid" = "13000";
      }
    else if name == "pinchflat" then
      {
        "oci.uid" = "998";
        "oci.gid" = "13000";
      }
    else
      { };

  instancesWithRawIdmap = name: project: rawIdmap: {
    ${name} = {
      remote = "tiny1";
      inherit project;
      config = {
        "raw.idmap" = rawIdmap;
      }
      // identityAccountConfig name;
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
      config = {
        "oci.uid" = "999";
        "oci.gid" = "13000";
      };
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

  declarationFixture =
    {
      instances ? { },
      workloads ? { },
    }:
    instanceDeclarationViolations { inherit instances workloads; };

  volumeDeclarationFixture =
    {
      instances ? { },
      storageVolumes ? { },
      hosts ? platform.hosts,
    }:
    volumeDeclarationViolations { inherit instances storageVolumes hosts; };

  dependsOnFixture =
    {
      instances ? { },
      storageVolumes ? { },
      images ? { },
    }:
    dependsOnViolations { inherit instances storageVolumes images; };

  profileFixture =
    {
      instances ? { },
      workloads ? { },
      hosts ? platform.hosts,
    }:
    profileViolations { inherit instances workloads hosts; };

  ociContractFixture =
    {
      workloads ? { },
      upgradeTiers ? null,
    }:
    ociContractViolations (
      { inherit workloads; } // lib.optionalAttrs (upgradeTiers != null) { inherit upgradeTiers; }
    );

  ociToolsFixture =
    {
      instances ? { },
      storageVolumes ? { },
    }:
    ociToolsViolations { inherit instances storageVolumes; };

  toolsDevice = properties: {
    name = "tools";
    type = "disk";
    properties = {
      source = "oci-tools-sops";
      path = "/tools";
    }
    // properties;
  };

  toolsVolume = {
    "oci-tools-sops" = {
      name = "oci-tools-sops";
      pool = "default";
      remote = "tiny1";
      project = "lab-default";
      lifecycle.prevent_destroy = true;
    };
  };

  sopsEntrypoint = "/tools/sops exec-env /persist/etc/sops/example.yaml /app";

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
      "name-mismatch" = {
        name = "other-name";
        remote = "tiny1";
        project = "lab-default";
        image = "oci-docker:example.invalid/pinned:1.1";
        depends_on = [
          "incus_storage_volume.missing-target"
          "incus_image.base-container-tiny1-lab-default"
          "incus_network.bridge0"
          "not-a-reference"
        ];
        config."oci.entrypoint" = sopsEntrypoint;
        config."security.nesting" = "true";
        device = [ (toolsDevice { }) ];
      };
      "profile-generated" = {
        name = "profile-generated";
        remote = "tiny1";
        project = "lab-default";
        image = "nixos/base/container";
        profiles = [ "default" ];
        lifecycle.ignore_changes = [ "image" ];
      };
      "shared-a" = {
        remote = "tiny1";
        project = "lab-default";
        device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared-vol";
              path = "/shared";
            };
          }
        ];
      };
      "shared-b" = {
        remote = "tiny1";
        project = "lab-default";
        device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared-vol";
              path = "/shared";
              readonly = "true";
            };
          }
        ];
      };
    };
    resources = {
      incus_project.validation = { };
    };
    workloads = {
      "gen-bad" = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "no-such-project";
      };
      "contract-bad" = {
        runtime = "oci";
        remote = "tiny1";
        project = "lab-default";
        profile = "no-such-profile";
        tier = "critical";
        oci.image = "oci-docker:example.invalid/pinned:1.0";
      };
      "profile-null" = {
        runtime = "nixos-container";
        remote = "starship";
        project = "lab-ai";
      };
      "profile-generated" = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
        profile = "nixos-container";
      };
    };
    storageVolumes = {
      "unguarded-vol" = {
        name = "unguarded-vol";
        pool = "default";
      };
      "vol-decl" = {
        name = "vol-decl-other";
        pool = "default";
        project = "lab-default";
        lifecycle.prevent_destroy = true;
      };
      "shared-vol" = {
        name = "shared-vol";
        pool = "default";
        project = "lab-default";
        lifecycle.prevent_destroy = true;
      };
      "pinned-vol" = {
        name = "pinned-vol";
        pool = "default";
        project = "lab-default";
        config."initial.uid" = "999";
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
    images = {
      "base-container-tiny1-lab-default" = { };
    };
    upgradeTiers = {
      default = [ "contract-bad" ];
      critical = [ ];
    };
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
    (expectNoViolations "proxy OCI contract ports declare listener" (
      proxyFixture
        (proxyDevice {
          listen = "tcp:0.0.0.0:9090";
          connect = "tcp:127.0.0.1:9090";
        })
        {
          workloads = {
            web = {
              runtime = "oci";
              ports = [
                { port = 8080; }
                { port = 9090; }
              ];
              oci.image = "oci-docker:example.invalid/pinned:1.0";
            };
          };
        }
    ))
    (expectViolations "proxy OCI undeclared listen port rejected"
      [ "proxy listen port tcp/9090 is not declared in workloads.web.ports" ]
      (
        proxyFixture
          (proxyDevice {
            listen = "tcp:0.0.0.0:9090";
            connect = "tcp:127.0.0.1:9090";
          })
          {
            workloads = {
              web = {
                runtime = "oci";
                ports = [ { port = 8080; } ];
                oci.image = "oci-docker:example.invalid/pinned:1.0";
              };
            };
          }
      )
    )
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
      [ "proxy listen port tcp/9090 is not declared in workloads.web.ports" ]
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
    (expectNoViolations "proxy loopback listen with lo interface allowed" (
      proxyFixture
        (proxyDevice {
          listen = "tcp:127.0.0.1:2019";
          connect = "tcp:127.0.0.1:2019";
        })
        {
          workloads.web.ports = [
            {
              port = 2019;
              protocol = "tcp";
              interfaces = [ "lo" ];
            }
          ];
        }
    ))
    (expectViolations "proxy loopback listen without lo interface rejected"
      [
        ''proxy listen port tcp/2019 is loopback-only and must be declared in workloads.web.ports with interfaces = [ "lo" ]''
      ]
      (
        proxyFixture
          (proxyDevice {
            listen = "tcp:127.0.0.1:2019";
            connect = "tcp:127.0.0.1:2019";
          })
          {
            workloads.web.ports = [
              {
                port = 2019;
                protocol = "tcp";
              }
            ];
          }
      )
    )
    (expectViolations "proxy IPv6 loopback listen without lo interface rejected"
      [ "proxy listen port tcp/2019 is loopback-only" ]
      (
        proxyFixture
          (proxyDevice {
            listen = "tcp:[::1]:2019";
            connect = "tcp:127.0.0.1:2019";
          })
          {
            workloads.web.ports = [
              {
                port = 2019;
                protocol = "tcp";
              }
            ];
          }
      )
    )
    (expectViolations "proxy localhost listen without lo interface rejected"
      [ "proxy listen port tcp/2019 is loopback-only" ]
      (
        proxyFixture
          (proxyDevice {
            listen = "tcp:localhost:2019";
            connect = "tcp:127.0.0.1:2019";
          })
          {
            workloads.web.ports = [
              {
                port = 2019;
                protocol = "tcp";
              }
            ];
          }
      )
    )
    (expectViolations "proxy loopback listen with additional interface rejected"
      [ "proxy listen port tcp/2019 is loopback-only" ]
      (
        proxyFixture
          (proxyDevice {
            listen = "tcp:127.0.0.1:2019";
            connect = "tcp:127.0.0.1:2019";
          })
          {
            workloads.web.ports = [
              {
                port = 2019;
                protocol = "tcp";
                interfaces = [
                  "lo"
                  "eth0"
                ];
              }
            ];
          }
      )
    )
    (expectNoViolations "proxy non-loopback listen with lo firewall scope allowed" (
      proxyFixture
        (proxyDevice {
          listen = "tcp:0.0.0.0:2019";
          connect = "tcp:127.0.0.1:2019";
        })
        {
          workloads.web.ports = [
            {
              port = 2019;
              protocol = "tcp";
              interfaces = [ "lo" ];
            }
          ];
        }
    ))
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
      instances = {
        a = {
          name = "a";
        };
        b = {
          name = "b";
        };
      };
    }))
    (expectNoViolations "routes with matching instance allowed" (routeFixture {
      workloadMetadata.a = {
        remote = "tiny1";
        routes.app = { };
      };
      instances.a = {
        name = "a";
      };
    }))
    (expectViolations "routes without instance rejected"
      [ "workloads.a declares Caddy route label(s) app but there is no resource.incus_instance.a" ]
      (routeFixture {
        workloadMetadata.a = {
          remote = "tiny1";
          routes.app = { };
        };
      })
    )
    (expectNoViolations "workload metadata without routes needs no instance" (routeFixture {
      workloadMetadata.a = {
        remote = "tiny1";
        routes = { };
      };
    }))
    (expectNoViolations "platform inline routes resolve to declared instances" (routeFixture {
      inherit (platform) inlineRoutes;
      instances.syncthing = {
        name = "syncthing";
      };
    }))
    (expectNoViolations "inline route to an unmanaged instance is not orphan checked" (routeFixture {
      inlineRoutes = builtins.filter (
        route: lib.hasInfix "haos.incus" (route.upstream or "")
      ) platform.inlineRoutes;
    }))
    (expectNoViolations "inline route to a host address is not orphan checked" (routeFixture {
      inlineRoutes = builtins.filter (
        route:
        builtins.elem route.label [
          "grafana"
          "incus"
        ]
      ) platform.inlineRoutes;
    }))
    (expectViolations "inline route to a missing instance rejected"
      [
        "inline Caddy route 'ghost' on remote 'tiny1' points at ghost.incus, but there is no resource.incus_instance.ghost"
      ]
      (routeFixture {
        inlineRoutes = [
          {
            remote = "tiny1";
            label = "ghost";
            host = "ghost.home.hyshka.com";
            upstream = "http://ghost.incus:8080";
            extra = "";
          }
        ];
      })
    )
    (expectViolations "inline route to a decommissioned workload rejected"
      [
        "inline Caddy route 'syncthing' on remote 'tiny1' points at syncthing.incus, but there is no resource.incus_instance.syncthing"
      ]
      (routeFixture {
        inherit (platform) inlineRoutes;
      })
    )
    (expectViolations "inline route to a declared workload without instance rejected"
      [ "there is no resource.incus_instance.media-arr" ]
      (routeFixture {
        inlineRoutes = [
          {
            remote = "tiny1";
            label = "media";
            host = "media.home.hyshka.com";
            upstream = "http://media-arr.incus:8989";
            extra = "";
          }
        ];
        workloads.media-arr = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectNoViolations "inline route to a declared workload with instance allowed" (routeFixture {
      inlineRoutes = [
        {
          remote = "tiny1";
          label = "media";
          host = "media.home.hyshka.com";
          upstream = "http://media-arr.incus:8989";
          extra = "";
        }
      ];
      workloads.media-arr = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
      };
      instances.media-arr = {
        name = "media-arr";
      };
    }))
    (expectViolations "routes duplicate label on same remote rejected"
      [ "duplicate Caddy route label 'app' on remote 'tiny1'" ]
      (routeFixture {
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
    (expectViolations "routes duplicate labels from contract workloads rejected"
      [
        "duplicate Caddy route label 'app' on remote 'tiny1'"
        "workload a"
        "workload b"
      ]
      (routeFixture {
        workloads = {
          a = {
            runtime = "oci";
            remote = "tiny1";
            routes.app.port = 8080;
          };
          b = {
            runtime = "nixos-container";
            remote = "tiny1";
            routes.app.port = 8081;
          };
        };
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
    (expectNoViolations "platform resource allowed workload types allowed" (platformResourceViolations {
      resources = {
        incus_instance.a = { };
        incus_storage_volume.b = { };
        incus_image.c = { };
      };
    }))
    (expectViolations "platform resource rejected"
      [ "resource.incus_project" "platform resources belong in host preseed" ]
      (platformResourceViolations {
        resources.incus_project.bad = { };
      })
    )
    (expectNoViolations "baseTargetViolations valid target" (baseTargetViolations {
      workloads.web = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
      };
      baseTargets = baseTargetsSample;
    }))
    (expectViolations "baseTargetViolations unknown target rejected"
      [ "workloads.web targets tiny1/lab-missing/container" ]
      (baseTargetViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-missing";
        };
        baseTargets = baseTargetsSample;
      })
    )
    (expectNoViolations "baseTargetViolations ignores OCI contract workloads" (baseTargetViolations {
      workloads.oci-app = {
        runtime = "oci";
        remote = "tiny1";
        project = "lab-missing";
        oci.image = "oci-docker:example.invalid/pinned:1.0";
      };
      baseTargets = baseTargetsSample;
    }))

    (expectNoViolations "contract valid closure workload" (contractViolations {
      workloads.web = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
        profile = "nixos-container";
        tier = "critical";
        nixos.configuration = { };
      };
    }))
    (expectNoViolations "contract closure workload may omit profile" (contractViolations {
      workloads.web = {
        runtime = "nixos-container";
        remote = "starship";
        project = "lab-default";
        nixos.configuration = { };
      };
    }))
    (expectNoViolations "contract valid OCI workload" (contractViolations {
      workloads.oci-app = {
        runtime = "oci";
        remote = "tiny1";
        project = "lab-default";
        oci = {
          image = "oci-docker:example.invalid/pinned:1.0";
          type = "container";
        };
      };
    }))
    (expectViolations "contract closure workload without nixos rejected"
      [ "workloads.web runtime nixos-container must set nixos.configuration" ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectViolations "contract closure workload with oci rejected"
      [ "workloads.web runtime nixos-container must not set oci" ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
          nixos.configuration = { };
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
      })
    )
    (expectViolations "contract OCI workload without image rejected"
      [ "workloads.oci-app runtime oci must set oci.image" ]
      (contractViolations {
        workloads.oci-app = {
          runtime = "oci";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectViolations "contract OCI workload with nixos rejected"
      [ "workloads.oci-app runtime oci must not set nixos" ]
      (contractViolations {
        workloads.oci-app = {
          runtime = "oci";
          remote = "tiny1";
          project = "lab-default";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
          nixos.configuration = { };
        };
      })
    )
    (expectViolations "contract OCI workload with tier rejected"
      [ "workloads.oci-app runtime oci must not set tier" ]
      (contractViolations {
        workloads.oci-app = {
          runtime = "oci";
          remote = "tiny1";
          project = "lab-default";
          tier = "critical";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
      })
    )
    (expectViolations "contract OCI workload with hold tier rejected"
      [ "workloads.oci-app runtime oci must not set tier; OCI workloads activate at apply time" ]
      (contractViolations {
        workloads.oci-app = {
          runtime = "oci";
          remote = "tiny1";
          project = "lab-default";
          tier = "hold";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
      })
    )
    (expectViolations "contract unknown remote rejected"
      [ "workloads.web targets remote no-such-remote, which platform.hosts does not declare" ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "no-such-remote";
          project = "lab-default";
          nixos.configuration = { };
        };
      })
    )
    (expectViolations "contract unknown project rejected"
      [ "workloads.web targets project no-such-project on tiny1, which platform.hosts does not declare" ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "no-such-project";
          nixos.configuration = { };
        };
      })
    )
    (expectViolations "contract unrestricted default project rejected"
      [ "workloads.web targets unrestricted project default" ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "default";
          nixos.configuration = { };
        };
      })
    )
    (expectViolations "contract profile outside project profiles rejected"
      [
        "workloads.web profile \"nixos-container\" is not in platform.hosts.starship.projects.lab-default.profiles"
      ]
      (contractViolations {
        workloads.web = {
          runtime = "nixos-container";
          remote = "starship";
          project = "lab-default";
          profile = "nixos-container";
          nixos.configuration = { };
        };
      })
    )

    (expectNoViolations "imageLifecycle generated with image ignore allowed" (imageLifecycleViolations {
      workloads.gen = {
        runtime = "nixos-container";
      };
      instances.gen = {
        image = "nixos/base/container";
        lifecycle.ignore_changes = [ "image" ];
      };
    }))
    (expectNoViolations "imageLifecycle OCI without image ignore allowed" (imageLifecycleViolations {
      workloads = { };
      instances.oci-app.image = "oci-docker:example.invalid/pinned:1.0";
    }))
    (expectNoViolations "imageLifecycle OCI contract workload without image ignore allowed"
      (imageLifecycleViolations {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
        instances.oci-app.image = "oci-docker:example.invalid/pinned:1.0";
      })
    )
    (expectViolations "imageLifecycle generated missing image ignore rejected"
      [ ''generated NixOS instance gen must list "image" in lifecycle.ignore_changes'' ]
      (imageLifecycleViolations {
        workloads.gen = {
          runtime = "nixos-container";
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
        workloads.gen = {
          runtime = "nixos-container";
        };
        instances.gen.lifecycle.ignore_changes = "image";
      })
    )
    (expectViolations "imageLifecycle OCI with image ignore rejected"
      [ "instance oci-app is not a generated NixOS instance and must not list" ]
      (imageLifecycleViolations {
        workloads = { };
        instances.oci-app = {
          image = "oci-docker:example.invalid/pinned:1.0";
          lifecycle.ignore_changes = [ "image" ];
        };
      })
    )
    (expectViolations "imageLifecycle OCI contract workload with image ignore rejected"
      [ "instance oci-app is not a generated NixOS instance and must not list" ]
      (imageLifecycleViolations {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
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
    (expectNoViolations "imageTag digest-only allowed" (imageTagViolations {
      instances.oci-app.image = "oci-github:kieraneglin/pinchflat@sha256:01b4f98aabaf3f5fe394213f7a32578c9e84e42080f52e2f8334021a4473b202";
    }))
    (expectNoViolations "imageTag base alias allowed" (imageTagViolations {
      instances.gen.image = "nixos/base/container";
    }))
    (expectViolations "imageTag :latest rejected" [ "must not use the :latest tag" ]
      (imageTagViolations {
        instances.oci-app.image = "oci-docker:example.invalid/app:latest";
      })
    )
    (expectViolations "imageTag untagged OCI rejected" [ "must be pinned by tag or digest" ]
      (imageTagViolations {
        instances.oci-app.image = "oci-docker:example.invalid/app";
      })
    )

    (expectNoViolations "imageAlias matching base alias allowed" (imageAliasViolations {
      workloads.web = {
        runtime = "nixos-container";
      };
      instances.web.image = "nixos/base/container";
    }))
    (expectViolations "imageAlias wrong alias rejected"
      [ ''generated NixOS instance web must use image "nixos/base/container"'' ]
      (imageAliasViolations {
        workloads.web = {
          runtime = "nixos-container";
        };
        instances.web.image = "nixos/base/virtual-machine";
      })
    )
    (expectNoViolations "imageAlias OCI contract image allowed" (imageAliasViolations {
      workloads.oci-app = {
        runtime = "oci";
        oci.image = "oci-docker:example.invalid/pinned:1.0";
      };
      instances.oci-app.image = "oci-docker:example.invalid/pinned:1.0";
    }))
    (expectViolations "imageAlias OCI contract image mismatch rejected"
      [ ''generated OCI instance oci-app must use image "oci-docker:example.invalid/pinned:1.0"'' ]
      (imageAliasViolations {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
        instances.oci-app.image = "oci-docker:example.invalid/pinned:2.0";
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
    (expectNoViolations "volume attached by subpath source allowed" (volumeAttachmentViolations {
      storageVolumes.data.name = "data";
      instances.app.device = [
        {
          type = "disk";
          properties.source = "data/subdir";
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
    (expectNoViolations "pinned volume shifted true allowed" (volumeShiftedViolations {
      storageVolumes.data.config."initial.uid" = "999";
      storageVolumes.data.config."security.shifted" = "true";
    }))
    (expectNoViolations "pinned gid volume shifted true allowed" (volumeShiftedViolations {
      storageVolumes.data.config."initial.gid" = "999";
      storageVolumes.data.config."security.shifted" = "true";
    }))
    (expectViolations "pinned volume shifted missing rejected"
      [
        ''incus_storage_volume.data must set config."security.shifted" = "true" when ownership is pinned''
      ]
      (volumeShiftedViolations {
        storageVolumes.data.config."initial.uid" = "999";
      })
    )
    (expectViolations "pinned volume shifted false rejected"
      [
        ''incus_storage_volume.data must set config."security.shifted" = "true" when ownership is pinned''
      ]
      (volumeShiftedViolations {
        storageVolumes.data.config."initial.uid" = "999";
        storageVolumes.data.config."security.shifted" = "false";
      })
    )
    (expectNoViolations "single volume without pins does not require shifted" (volumeShiftedViolations {
      instances.a.device = [
        {
          name = "data";
          type = "disk";
          properties.source = "data";
        }
      ];
      storageVolumes.data.name = "data";
    }))
    (expectNoViolations "shared volume without pinned ownership does not require shifted"
      (volumeShiftedViolations {
        storageVolumes.shared.name = "shared";
        instances.a.device = [
          {
            name = "shared";
            type = "disk";
            properties.source = "shared";
          }
        ];
        instances.b.device = [
          {
            name = "shared";
            type = "disk";
            properties.source = "shared";
          }
        ];
      })
    )
    (expectNoViolations "shared volume readonly on every attachment allowed"
      (sharedVolumeReadonlyViolations {
        storageVolumes.shared = {
          name = "shared";
        };
        instances.a.device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared";
              path = "/shared";
              readonly = "true";
            };
          }
        ];
        instances.b.device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared";
              path = "/shared";
              readonly = "true";
            };
          }
        ];
      })
    )
    (expectNoViolations "single attachment volume writable allowed" (sharedVolumeReadonlyViolations {
      storageVolumes.shared = {
        name = "shared";
      };
      instances.a.device = [
        {
          name = "shared";
          type = "disk";
          properties = {
            source = "shared";
            path = "/shared";
          };
        }
      ];
    }))
    (expectViolations "shared volume writable attachment rejected"
      [
        ''incus_instance.b device "shared" attaches shared volume shared writable; shared volumes must mount read-only (readonly = "true")''
      ]
      (sharedVolumeReadonlyViolations {
        storageVolumes.shared = {
          name = "shared";
        };
        instances.a.device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared";
              path = "/shared";
              readonly = "true";
            };
          }
        ];
        instances.b.device = [
          {
            name = "shared";
            type = "disk";
            properties = {
              source = "shared";
              path = "/shared";
            };
          }
        ];
      })
    )

    (expectNoViolations "identity bindery allowed raw.idmap" (identityFixture {
      instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999 999\ngid 13000 13000";
    }))
    (expectViolations "identity bindery missing oci pins rejected"
      [
        "incus_instance.bindery must set oci.uid"
        "incus_instance.bindery must set oci.gid"
      ]
      (identityFixture {
        instances.bindery = {
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectNoViolations "identity immich both 999 999 allowed in lab-gpu" (identityFixture {
      instances.immich = {
        remote = "tiny1";
        project = "lab-gpu";
        config."raw.idmap" = "both 999 999";
      };
    }))
    (expectViolations "identity raw.idmap host and container 0 rejected"
      [ ''raw.idmap line "both 0 0" is not an allowed pinned line'' ]
      (identityFixture {
        instances = instancesWithRawIdmap "immich" "lab-gpu" "both 0 0";
      })
    )
    (expectViolations "identity raw.idmap outside workload allowlist rejected"
      [ "not an allowed pinned line" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 1000 999";
      })
    )
    (expectViolations "identity raw.idmap malformed line rejected" [ "not an allowed pinned line" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999";
      })
    )
    (expectViolations "identity raw.idmap unknown workload rejected" [ "not an allowed pinned line" ]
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
    (expectViolations "identity raw.idmap non-string rejected" [ "raw.idmap must be a string" ]
      (identityFixture {
        instances."bindery".config."raw.idmap" = 999;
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
    (expectViolations "identity oci.uid borrowed from other workload rejected" [ "bindery oci.uid" ]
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
    (expectNoViolations "identity volume without initial pins allowed" (identityFixture {
      instances = binderyInstanceWithVolume;
      storageVolumes = {
        "bindery-config" = {
          name = "bindery-config";
          lifecycle.prevent_destroy = true;
        };
      };
    }))
    (expectViolations "identity raw.idmap reversed range rejected" [ "not an allowed pinned line" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999-997 997-999";
      })
    )
    (expectViolations "identity raw.idmap with extra field rejected" [ "not an allowed pinned line" ]
      (identityFixture {
        instances = instancesWithRawIdmap "bindery" "lab-default" "uid 999 999 999";
      })
    )

    (expectNoViolations "declaration instance matches contract allowed" (declarationFixture {
      workloads.web = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
      };
      instances.web = {
        name = "web";
        remote = "tiny1";
        project = "lab-default";
      };
    }))
    (expectViolations "declaration instance name must match key"
      [ ''incus_instance.web must set name = "web", got "other"'' ]
      (declarationFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
        instances.web = {
          name = "other";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectViolations "declaration instance remote must match contract"
      [ ''incus_instance.web remote "starship" must match workloads.web.remote "tiny1"'' ]
      (declarationFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
        instances.web = {
          name = "web";
          remote = "starship";
          project = "lab-default";
        };
      })
    )
    (expectViolations "declaration instance project must match contract"
      [ ''incus_instance.web project "lab-gpu" must match workloads.web.project "lab-default"'' ]
      (declarationFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
        instances.web = {
          name = "web";
          remote = "tiny1";
          project = "lab-gpu";
        };
      })
    )
    (expectViolations "declaration workload without instance rejected"
      [ "workloads.web has no resource.incus_instance.web" ]
      (declarationFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectViolations "declaration instance without workload rejected"
      [ "incus_instance.rogue is not a declared workload" ]
      (declarationFixture {
        instances.rogue = {
          name = "rogue";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )

    (expectNoViolations "volume declaration explicit fields allowed" (volumeDeclarationFixture {
      storageVolumes.data = {
        name = "data";
        pool = "default";
        remote = "tiny1";
        project = "lab-default";
        lifecycle.prevent_destroy = true;
      };
      instances.app = {
        remote = "tiny1";
        project = "lab-default";
        device = [
          {
            name = "data";
            type = "disk";
            properties = {
              pool = "default";
              source = "data";
              path = "/data";
            };
          }
        ];
      };
    }))
    (expectNoViolations "volume pool in project access list allowed" (volumeDeclarationFixture {
      storageVolumes.data = {
        name = "data";
        pool = "storage";
        remote = "tiny1";
        project = "default";
        lifecycle.prevent_destroy = true;
      };
    }))
    (expectNoViolations "host bind disk device without pool allowed" (volumeDeclarationFixture {
      instances.app = {
        remote = "tiny1";
        project = "lab-default";
        device = [
          {
            name = "bind";
            type = "disk";
            properties = {
              source = "/mnt/storage/hyshka";
              path = "/media";
            };
          }
        ];
      };
    }))
    (expectViolations "volume disallowed pool rejected"
      [
        ''incus_storage_volume.data pool "storage" is not accessible to project lab-default on remote tiny1 (allowed: default)''
      ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "storage";
          remote = "tiny1";
          project = "lab-default";
          lifecycle.prevent_destroy = true;
        };
      })
    )
    (expectViolations "volume missing pool rejected"
      [ "incus_storage_volume.data must set an explicit pool, got null" ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          remote = "tiny1";
          project = "lab-default";
          lifecycle.prevent_destroy = true;
        };
      })
    )
    (expectViolations "disk device disallowed pool rejected"
      [
        ''incus_instance.app device "data" pool "storage" is not accessible to project lab-default on remote tiny1 (allowed: default)''
      ]
      (volumeDeclarationFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          device = [
            {
              name = "data";
              type = "disk";
              properties = {
                pool = "storage";
                source = "data";
                path = "/data";
              };
            }
          ];
        };
      })
    )
    (expectViolations "project pool missing from host pools rejected"
      [
        ''platform.hosts.tiny1.projects.lab-default.pools references pool "missing", which platform.hosts.tiny1.pools does not declare''
      ]
      (volumeDeclarationFixture {
        hosts.tiny1 = {
          pools.default = { };
          projects.lab-default.pools = [
            "default"
            "missing"
          ];
        };
      })
    )
    (expectViolations "volume name must match key"
      [ ''incus_storage_volume.data must set name = "data", got "other"'' ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "other";
          pool = "default";
          remote = "tiny1";
          project = "lab-default";
        };
      })
    )
    (expectViolations "volume missing remote rejected"
      [ "incus_storage_volume.data must set an explicit remote" ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "default";
          project = "lab-default";
        };
      })
    )
    (expectViolations "volume missing project rejected"
      [ "incus_storage_volume.data must set an explicit project" ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "default";
          remote = "tiny1";
        };
      })
    )
    (expectViolations "volume unknown remote rejected"
      [ "incus_storage_volume.data targets remote no-such-remote, which platform.hosts does not declare" ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "default";
          remote = "no-such-remote";
          project = "lab-default";
        };
      })
    )
    (expectViolations "volume unknown project rejected"
      [
        "incus_storage_volume.data targets project no-such-project on tiny1, which platform.hosts does not declare"
      ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "default";
          remote = "tiny1";
          project = "no-such-project";
        };
      })
    )
    (expectViolations "volume attached from another project rejected"
      [
        "incus_storage_volume.data is attached to incus_instance.app in tiny1/lab-gpu, but the volume is declared in tiny1/lab-default"
      ]
      (volumeDeclarationFixture {
        storageVolumes.data = {
          name = "data";
          pool = "default";
          remote = "tiny1";
          project = "lab-default";
        };
        instances.app = {
          remote = "tiny1";
          project = "lab-gpu";
          device = [
            {
              name = "data";
              type = "disk";
              properties = {
                pool = "default";
                source = "data";
                path = "/data";
              };
            }
          ];
        };
      })
    )

    (expectNoViolations "depends_on existing volume and base image allowed" (dependsOnFixture {
      instances.app.depends_on = [
        "incus_storage_volume.data"
        "incus_image.base-container-tiny1-lab-default"
      ];
      storageVolumes.data = {
        name = "data";
      };
      images."base-container-tiny1-lab-default" = { };
    }))
    (expectViolations "depends_on missing volume rejected"
      [
        ''incus_instance.app depends_on entry "incus_storage_volume.missing" does not match any declared resource''
      ]
      (dependsOnFixture {
        instances.app.depends_on = [ "incus_storage_volume.missing" ];
      })
    )
    (expectViolations "depends_on missing base image rejected"
      [
        ''incus_instance.app depends_on entry "incus_image.base-container-tiny1-lab-gpu" does not match any declared resource''
      ]
      (dependsOnFixture {
        instances.app.depends_on = [ "incus_image.base-container-tiny1-lab-gpu" ];
        images."base-container-tiny1-lab-default" = { };
      })
    )
    (expectViolations "depends_on malformed entry rejected"
      [ ''incus_instance.app depends_on entry "incus_storage_volume" must be <resource_type>.<name>'' ]
      (dependsOnFixture {
        instances.app.depends_on = [ "incus_storage_volume" ];
      })
    )
    (expectViolations "depends_on unknown resource type rejected"
      [
        ''incus_instance.app depends_on entry "incus_network.bridge0" references unknown resource type incus_network''
      ]
      (dependsOnFixture {
        instances.app.depends_on = [ "incus_network.bridge0" ];
      })
    )
    (expectViolations "depends_on on a storage volume is validated too"
      [
        ''incus_storage_volume.data depends_on entry "incus_storage_volume.missing" does not match any declared resource''
      ]
      (dependsOnFixture {
        storageVolumes.data = {
          name = "data";
          depends_on = [ "incus_storage_volume.missing" ];
        };
      })
    )

    (expectNoViolations "profile null allowed when project lists default" (profileFixture {
      workloads.web = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
      };
      instances.web = {
        name = "web";
        remote = "tiny1";
        project = "lab-default";
      };
    }))
    (expectNoViolations "profile listed and generated profiles match allowed" (profileFixture {
      workloads.web = {
        runtime = "nixos-container";
        remote = "tiny1";
        project = "lab-default";
        profile = "nixos-container";
      };
      instances.web = {
        name = "web";
        remote = "tiny1";
        project = "lab-default";
        profiles = [ "nixos-container" ];
      };
    }))
    (expectViolations "profile null rejected when project omits default"
      [
        ''workloads.web omits profile, but platform.hosts.starship.projects.lab-ai.profiles does not list "default"''
      ]
      (profileFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "starship";
          project = "lab-ai";
        };
        instances.web = {
          name = "web";
          remote = "starship";
          project = "lab-ai";
        };
      })
    )
    (expectViolations "generated profiles must match contract profile"
      [ ''incus_instance.web profiles ["default"] must match workloads.web.profile "nixos-container"'' ]
      (profileFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
          profile = "nixos-container";
        };
        instances.web = {
          name = "web";
          remote = "tiny1";
          project = "lab-default";
          profiles = [ "default" ];
        };
      })
    )
    (expectViolations "generated profiles must be absent when profile is null"
      [ "incus_instance.web must not set profiles when workloads.web.profile is null" ]
      (profileFixture {
        workloads.web = {
          runtime = "nixos-container";
          remote = "tiny1";
          project = "lab-default";
        };
        instances.web = {
          name = "web";
          remote = "tiny1";
          project = "lab-default";
          profiles = [ "default" ];
        };
      })
    )

    (expectNoViolations "OCI contract workload outside tiers allowed" (ociContractFixture {
      workloads.oci-app = {
        runtime = "oci";
        oci.image = "oci-docker:example.invalid/pinned:1.0";
      };
      upgradeTiers = {
        default = [ ];
        critical = [ ];
      };
    }))
    (expectNoViolations "closure workload in a tier allowed" (ociContractFixture {
      workloads.web = {
        runtime = "nixos-container";
      };
      upgradeTiers = {
        default = [ "web" ];
        critical = [ ];
      };
    }))
    (expectViolations "OCI workload in an upgrade tier rejected"
      [ "workloads.oci-app runtime oci must not appear in upgradeTiers" ]
      (ociContractFixture {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
        upgradeTiers = {
          default = [ "oci-app" ];
          critical = [ ];
        };
      })
    )
    (expectViolations "OCI contract latest image rejected"
      [
        ''workloads.oci-app oci.image "oci-docker:example.invalid/app:latest" must not use the :latest tag''
      ]
      (ociContractFixture {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/app:latest";
        };
        upgradeTiers = {
          default = [ ];
          critical = [ ];
        };
      })
    )
    (expectViolations "OCI contract untagged image rejected"
      [ ''workloads.oci-app oci.image "oci-docker:example.invalid/app" must be pinned by tag or digest'' ]
      (ociContractFixture {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/app";
        };
        upgradeTiers = {
          default = [ ];
          critical = [ ];
        };
      })
    )

    (expectNoViolations "tools volume read-only on tiny1/lab-default allowed" (ociToolsFixture {
      instances.app = {
        remote = "tiny1";
        project = "lab-default";
        config."oci.entrypoint" = sopsEntrypoint;
        config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
        device = [ (toolsDevice { readonly = "true"; }) ];
      };
      storageVolumes = toolsVolume;
    }))
    (expectNoViolations "sops entrypoint nesting false allowed" (ociToolsFixture {
      instances.app = {
        remote = "tiny1";
        project = "lab-default";
        config."oci.entrypoint" = sopsEntrypoint;
        config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
        config."security.nesting" = "false";
        device = [ (toolsDevice { readonly = "true"; }) ];
      };
      storageVolumes = toolsVolume;
    }))
    (expectViolations "sops entrypoint nesting enabled rejected"
      [ "incus_instance.app must not enable security.nesting" ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."oci.entrypoint" = sopsEntrypoint;
          config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
          config."security.nesting" = "true";
          device = [ (toolsDevice { readonly = "true"; }) ];
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "key path without tools entrypoint nesting enabled rejected"
      [ "incus_instance.app must not enable security.nesting" ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
          config."security.nesting" = "true";
        };
      })
    )
    (expectViolations "tools mount without sops entrypoint nesting enabled rejected"
      [ "incus_instance.app must not enable security.nesting" ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."security.nesting" = "true";
          device = [ (toolsDevice { readonly = "true"; }) ];
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "tools volume writable mount rejected"
      [ ''incus_instance.app device "tools" must mount oci-tools-sops read-only (readonly = "true")'' ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          device = [ (toolsDevice { }) ];
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "tools volume outside tiny1/lab-default rejected"
      [
        "incus_instance.app in starship/lab-ai must not mount oci-tools-sops; only workloads in tiny1/lab-default may use it"
      ]
      (ociToolsFixture {
        instances.app = {
          remote = "starship";
          project = "lab-ai";
          device = [ (toolsDevice { readonly = "true"; }) ];
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "sops entrypoint without tools mount rejected"
      [
        "incus_instance.app runs /tools/sops in oci.entrypoint but does not mount the oci-tools-sops volume"
      ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."oci.entrypoint" = sopsEntrypoint;
          config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "sops entrypoint without key path rejected"
      [
        ''incus_instance.app must set config."environment.SOPS_AGE_KEY_FILE" to /persist/etc/sops/age.key''
      ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."oci.entrypoint" = sopsEntrypoint;
          device = [ (toolsDevice { readonly = "true"; }) ];
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "wrong sops key path rejected"
      [
        ''incus_instance.app must set config."environment.SOPS_AGE_KEY_FILE" to /persist/etc/sops/age.key''
      ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          config."environment.SOPS_AGE_KEY_FILE" = "/etc/sops/age.key";
        };
        storageVolumes = toolsVolume;
      })
    )
    (expectViolations "tools mount without declared volume rejected"
      [
        "incus_instance.app mounts oci-tools-sops, which must be declared as resource.incus_storage_volume.oci-tools-sops"
      ]
      (ociToolsFixture {
        instances.app = {
          remote = "tiny1";
          project = "lab-default";
          device = [ (toolsDevice { readonly = "true"; }) ];
        };
      })
    )
    (expectViolations "tools volume declared outside tiny1/lab-default rejected"
      [ "incus_storage_volume.oci-tools-sops must be declared in tiny1/lab-default" ]
      (ociToolsFixture {
        storageVolumes."oci-tools-sops" = {
          name = "oci-tools-sops";
          remote = "starship";
          project = "lab-ai";
          lifecycle.prevent_destroy = true;
        };
      })
    )

    (expectNoViolations "imageLifecycle OCI instance may ignore other attributes"
      (imageLifecycleViolations {
        workloads.oci-app = {
          runtime = "oci";
          oci.image = "oci-docker:example.invalid/pinned:1.0";
        };
        instances.oci-app = {
          image = "oci-docker:example.invalid/pinned:1.0";
          lifecycle.ignore_changes = [ "config" ];
        };
      })
    )

    (expectEqual "allViolations empty input" (allViolations { inlineRoutes = [ ]; }) [ ])
    (expectEqual "allViolations composes every named validator in order" (allViolations kitchenSink) (
      unixCharViolations kitchenSink
      ++ proxyViolations kitchenSink
      ++ routeViolations kitchenSink
      ++ baseViolations kitchenSink
      ++ platformResourceViolations kitchenSink
      ++ imageTagViolations kitchenSink
      ++ imageLifecycleViolations kitchenSink
      ++ imageAliasViolations kitchenSink
      ++ baseTargetViolations kitchenSink
      ++ volumeGuardViolations kitchenSink
      ++ volumeShiftedViolations kitchenSink
      ++ volumeAttachmentViolations kitchenSink
      ++ sharedVolumeReadonlyViolations kitchenSink
      ++ identityAllowlistViolations kitchenSink
      ++ contractViolations kitchenSink
      ++ instanceDeclarationViolations kitchenSink
      ++ volumeDeclarationViolations kitchenSink
      ++ dependsOnViolations kitchenSink
      ++ profileViolations kitchenSink
      ++ ociContractViolations kitchenSink
      ++ ociToolsViolations kitchenSink
    ))
    (expectEqual "allViolations fixture hits unixCharViolations" (
      unixCharViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits proxyViolations" (proxyViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits routeViolations" (routeViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits baseViolations" (baseViolations kitchenSink != [ ]) true)
    (expectEqual "allViolations fixture hits platformResourceViolations" (
      platformResourceViolations kitchenSink != [ ]
    ) true)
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
    (expectEqual "allViolations fixture hits volumeShiftedViolations" (
      volumeShiftedViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits volumeAttachmentViolations" (
      volumeAttachmentViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits sharedVolumeReadonlyViolations" (
      sharedVolumeReadonlyViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits identityAllowlistViolations" (
      identityAllowlistViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits contractViolations" (
      contractViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits instanceDeclarationViolations" (
      instanceDeclarationViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits volumeDeclarationViolations" (
      volumeDeclarationViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits dependsOnViolations" (
      dependsOnViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits profileViolations" (
      profileViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits ociContractViolations" (
      ociContractViolations kitchenSink != [ ]
    ) true)
    (expectEqual "allViolations fixture hits ociToolsViolations" (
      ociToolsViolations kitchenSink != [ ]
    ) true)

    (expectEqual "project.workloadMetadata derives contract routes and activation"
      (projectMod.workloadMetadata {
        workloads = {
          web = {
            runtime = "nixos-container";
            remote = "tiny1";
            project = "lab-default";
            routes.app.port = 8080;
          };
          oci-app = {
            runtime = "oci";
            remote = "tiny1";
            project = "lab-default";
            routes.app.port = 9090;
          };
        };
      })
      {
        web = {
          remote = "tiny1";
          project = "lab-default";
          cacheUrl = "http://10.223.27.1:5751";
          activation = "closure";
          routes.app = {
            host = "app.home.hyshka.com";
            upstream = "http://web.incus:8080";
          };
        };
        oci-app = {
          remote = "tiny1";
          project = "lab-default";
          cacheUrl = "http://10.223.27.1:5751";
          activation = "tofu";
          routes.app = {
            host = "app.home.hyshka.com";
            upstream = "http://oci-app.incus:9090";
          };
        };
      }
    )
    (expectEqual "project.exposedPorts derives contract ports only"
      (projectMod.exposedPorts {
        workloads = {
          web = {
            runtime = "nixos-container";
            remote = "tiny1";
            ports = [
              {
                port = 8080;
                protocol = "tcp";
                interfaces = [ ];
              }
            ];
          };
          oci-app = {
            runtime = "oci";
            remote = "tiny1";
            ports = [
              {
                port = 9090;
                protocol = "tcp";
                interfaces = [ ];
              }
            ];
          };
        };
      })
      {
        tiny1 = {
          tcp = [
            {
              port = 9090;
              interfaces = [ ];
            }
            {
              port = 8080;
              interfaces = [ ];
            }
          ];
          udp = [ ];
        };
      }
    )
    (expectEqual "project.upgradeTiers keeps only closure workloads"
      (projectMod.upgradeTiers {
        workloads = {
          oci-app = {
            runtime = "oci";
            tier = null;
          };
          web = {
            runtime = "nixos-container";
            tier = "critical";
          };
          other = {
            runtime = "nixos-container";
          };
        };
      })
      {
        default = [ "other" ];
        critical = [ "web" ];
      }
    )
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
    ++ (expectEqual "production units are all closure workloads" (builtins.filter (
      name: baselineMeta.workloadMetadata.${name}.activation != "closure"
    ) (builtins.attrNames baselineMeta.incusUnits)) [ ])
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
    ++ (expectEqual "workload ai does not open TCP 22 ranges" (lib.any (
      range: range.from <= 22 && 22 <= range.to
    ) aiSystemConfig.networking.firewall.allowedTCPPortRanges) false)
    ++ (expectEqual "workload ai sops keyFile path" aiSystemConfig.sops.age.keyFile
      platform.sopsKeyPath
    )
    ++
      integrationFailureChecks "proxy invalid integration"
        {
          workloads."validation-proxy" = {
            runtime = "oci";
            ports = [
              {
                port = 12345;
                protocol = "tcp";
              }
            ];
            oci = {
              image = "oci-docker:example.invalid/pinned:1.0";
              type = "container";
            };
          };
          resource.incus_instance."validation-proxy" = {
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
      integrationFailureChecks "unrestricted default project invalid integration"
        {
          workloads."validation-default-project" = {
            runtime = "oci";
            project = "default";
            oci.image = "oci-docker:example.invalid/pinned:9.0";
          };
        }
        [
          "workloads.validation-default-project targets unrestricted project default; use a restricted project"
        ]
    ++
      integrationFailureChecks "platform resource invalid integration"
        {
          resource.incus_project."validation-project" = {
            name = "validation-project";
          };
        }
        [
          "resource.incus_project is not a workload resource"
          "platform resources belong in host preseed"
        ]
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
        ]
    ++
      integrationFailureChecks "loopback proxy scope invalid integration"
        {
          workloads."validation-loopback" = {
            runtime = "oci";
            ports = [
              {
                port = 12348;
                protocol = "tcp";
              }
            ];
            oci.image = "oci-docker:example.invalid/pinned:7.0";
          };
          resource.incus_instance."validation-loopback" = {
            device = [
              {
                name = "admin";
                type = "proxy";
                properties = {
                  listen = "tcp:127.0.0.1:12348";
                  connect = "tcp:127.0.0.1:12348";
                  bind = "host";
                };
              }
            ];
          };
        }
        [
          "proxy listen port tcp/12348 is loopback-only and must be declared in workloads.validation-loopback.ports with interfaces = [ \"lo\" ]"
        ]
    ++
      integrationFailureChecks "unshifted pinned volume invalid integration"
        {
          resource.incus_storage_volume."validation-unshifted" = {
            name = "validation-unshifted";
            remote = "tiny1";
            project = "lab-default";
            pool = "default";
            config."initial.uid" = "999";
            lifecycle.prevent_destroy = true;
          };
        }
        [
          ''incus_storage_volume.validation-unshifted must set config."security.shifted" = "true" when ownership is pinned''
        ]
    ++
      integrationFailureChecks "missing OCI pin invalid integration"
        {
          resource.incus_instance.bindery.config = lib.mkForce {
            "raw.idmap" = "uid 999 999\ngid 13000 13000";
          };
        }
        [
          "incus_instance.bindery must set oci.uid"
          "incus_instance.bindery must set oci.gid"
        ]
    ++ integrationFailureChecks "OCI secret nesting invalid integration" {
      workloads."validation-nesting" = {
        runtime = "oci";
        oci.image = "oci-docker:example.invalid/pinned:8.0";
      };
      resource.incus_instance."validation-nesting" = {
        config."oci.entrypoint" = "/tools/sops exec-env /persist/etc/sops/validation.yaml /app";
        config."environment.SOPS_AGE_KEY_FILE" = "/persist/etc/sops/age.key";
        config."security.nesting" = "true";
        device = [
          {
            name = "tools";
            type = "disk";
            properties = {
              source = "oci-tools-sops";
              path = "/tools";
              readonly = "true";
            };
          }
        ];
      };
    } [ "incus_instance.validation-nesting must not enable security.nesting" ];

  extraIntegrationAssertions =
    let
      evaluated = evaluate [
        {
          workloads."validation-ports-only" = {
            runtime = "oci";
            ports = [
              {
                port = 12346;
                protocol = "tcp";
              }
            ];
            oci.image = "oci-docker:example.invalid/pinned:2.0";
          };
          resource.incus_instance."validation-ports-only" = {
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
      failedMessages = map (a: a.message) (builtins.filter (a: !a.assertion) evaluated.assertions);
    in
    expectEqual "workloads.ports declares proxy listen ports through config.nix" failedMessages [ ];

  portRangeAssertionCheck =
    let
      evaluated = evaluate [
        {
          workloads."validation-port-range" = {
            runtime = "nixos-container";
            remote = "tiny1";
            project = "lab-default";
            nixos.configuration = {
              networking.firewall.allowedTCPPortRanges = [
                {
                  from = 20;
                  to = 25;
                }
              ];
            };
          };
        }
      ];
      systemConfig = evaluated._meta.incusUnits."validation-port-range".system.config;
      failedMessages = map (a: a.message) (builtins.filter (a: !a.assertion) systemConfig.assertions);
    in
    expectViolations "TCP 22 range assertion fails" [
      "workload validation-port-range must not open TCP port 22"
    ] failedMessages;

  contractIntegrationAssertions =
    let
      evaluated = evaluate [
        {
          workloads."validation-oci" = {
            runtime = "oci";
            oci = {
              image = "oci-docker:example.invalid/pinned:3.0";
              type = "container";
            };
          };
        }
      ];
      instance = evaluated.config.resource.incus_instance."validation-oci";
      unitNames = builtins.attrNames evaluated._meta.incusUnits;
      tierNames = lib.concatLists (lib.attrValues evaluated._meta.upgradeTiers);
      messages = map (a: a.message) (builtins.filter (a: !a.assertion) evaluated.assertions);
    in
    expectEqual "OCI contract workload has no failing assertions" messages [ ]
    ++
      expectEqual "OCI contract workload is not a closure unit" (builtins.elem "validation-oci" unitNames)
        false
    ++
      expectEqual "OCI contract workload is in no upgrade tier" (builtins.elem "validation-oci" tierNames)
        false
    ++ expectEqual "OCI contract instance name" instance.name "validation-oci"
    ++ expectEqual "OCI contract instance remote" instance.remote "tiny1"
    ++ expectEqual "OCI contract instance project" instance.project "lab-default"
    ++ expectEqual "OCI contract instance image" instance.image "oci-docker:example.invalid/pinned:3.0"
    ++ expectEqual "OCI contract instance type" instance.type "container"
    ++ expectEqual "OCI contract instance omits profiles" (instance ? profiles) false
    ++ expectEqual "OCI contract instance does not ignore image changes" (instance ? lifecycle) false;

  contractFailureAssertions =
    integrationFailureChecks "contract profile invalid integration"
      {
        workloads."validation-profile" = {
          runtime = "nixos-container";
          remote = "starship";
          project = "lab-default";
          profile = "nixos-container";
          nixos.configuration = { };
        };
      }
      [
        "workloads.validation-profile profile \"nixos-container\" is not in platform.hosts.starship.projects.lab-default.profiles"
      ]
    ++ integrationFailureChecks "contract OCI tier invalid integration" {
      workloads."validation-oci-tier" = {
        runtime = "oci";
        tier = "critical";
        oci.image = "oci-docker:example.invalid/pinned:4.0";
      };
    } [ "workloads.validation-oci-tier runtime oci must not set tier" ]
    ++ integrationFailureChecks "contract closure without nixos invalid integration" {
      workloads."validation-no-nixos" = {
        runtime = "nixos-vm";
        remote = "tiny1";
        project = "lab-default";
      };
    } [ "workloads.validation-no-nixos runtime nixos-vm must set nixos.configuration" ]
    ++ integrationFailureChecks "contract OCI unknown project invalid integration" {
      workloads."validation-oci-project" = {
        runtime = "oci";
        project = "no-such-project";
        oci.image = "oci-docker:example.invalid/pinned:5.0";
      };
    } [ "workloads.validation-oci-project targets project no-such-project on tiny1" ]
    ++
      integrationFailureChecks "contract OCI latest image invalid integration"
        {
          workloads."validation-oci-latest" = {
            runtime = "oci";
            oci.image = "oci-docker:example.invalid/pinned:latest";
          };
        }
        [
          ''incus_instance.validation-oci-latest image "oci-docker:example.invalid/pinned:latest" must not use the :latest tag''
        ];

  declarationFailureAssertions =
    integrationFailureChecks "instance name mismatch invalid integration" {
      resource.incus_instance."validation-name" = {
        name = "validation-other";
        remote = "tiny1";
        project = "lab-default";
        type = "container";
        image = "oci-docker:example.invalid/pinned:7.0";
      };
    } [ ''incus_instance.validation-name must set name = "validation-name", got "validation-other"'' ]
    ++ integrationFailureChecks "undeclared instance invalid integration" {
      resource.incus_instance."validation-rogue" = {
        name = "validation-rogue";
        remote = "tiny1";
        project = "lab-default";
        type = "container";
        image = "oci-docker:example.invalid/pinned:8.0";
      };
    } [ "incus_instance.validation-rogue is not a declared workload" ]
    ++
      integrationFailureChecks "instance project mismatch invalid integration"
        {
          workloads."validation-project-drift" = {
            runtime = "oci";
            project = "lab-default";
            oci.image = "oci-docker:example.invalid/pinned:9.0";
          };
          resource.incus_instance."validation-project-drift" = {
            project = lib.mkForce "lab-gpu";
          };
        }
        [
          ''incus_instance.validation-project-drift project "lab-gpu" must match workloads.validation-project-drift.project "lab-default"''
        ]
    ++ integrationFailureChecks "volume missing remote invalid integration" {
      resource.incus_storage_volume."validation-vol" = {
        name = "validation-vol";
        pool = "default";
        project = "lab-default";
        lifecycle.prevent_destroy = true;
      };
      resource.incus_instance."validation-vol-owner" = {
        name = "validation-vol-owner";
        remote = "tiny1";
        project = "lab-default";
        type = "container";
        image = "oci-docker:example.invalid/pinned:10.0";
        device = [
          {
            name = "vol";
            type = "disk";
            properties = {
              pool = "default";
              source = "validation-vol";
              path = "/vol";
            };
          }
        ];
      };
    } [ "incus_storage_volume.validation-vol must set an explicit remote" ]
    ++
      integrationFailureChecks "volume disallowed pool invalid integration"
        {
          workloads."validation-pool" = {
            runtime = "oci";
            oci.image = "oci-docker:example.invalid/pinned:13.0";
          };
          resource.incus_storage_volume."validation-pool-vol" = {
            name = "validation-pool-vol";
            pool = "storage";
            remote = "tiny1";
            project = "lab-default";
            lifecycle.prevent_destroy = true;
          };
          resource.incus_instance."validation-pool" = {
            name = "validation-pool";
            remote = "tiny1";
            project = "lab-default";
            device = [
              {
                name = "vol";
                type = "disk";
                properties = {
                  pool = "storage";
                  source = "validation-pool-vol";
                  path = "/vol";
                };
              }
            ];
          };
        }
        [
          ''incus_storage_volume.validation-pool-vol pool "storage" is not accessible to project lab-default on remote tiny1 (allowed: default)''
          ''incus_instance.validation-pool device "vol" pool "storage" is not accessible to project lab-default on remote tiny1 (allowed: default)''
        ]
    ++
      integrationFailureChecks "depends_on missing target invalid integration"
        {
          workloads."validation-depends" = {
            runtime = "oci";
            oci.image = "oci-docker:example.invalid/pinned:11.0";
          };
          resource.incus_instance."validation-depends" = {
            depends_on = [ "incus_storage_volume.validation-missing" ];
          };
        }
        [
          ''incus_instance.validation-depends depends_on entry "incus_storage_volume.validation-missing" does not match any declared resource''
        ]
    ++
      integrationFailureChecks "profile null without default invalid integration"
        {
          workloads."validation-profile-null" = {
            runtime = "nixos-container";
            remote = "starship";
            project = "lab-ai";
            nixos.configuration = { };
          };
        }
        [
          ''workloads.validation-profile-null omits profile, but platform.hosts.starship.projects.lab-ai.profiles does not list "default"''
        ]
    ++
      integrationFailureChecks "tools volume writable invalid integration"
        {
          workloads."validation-tools" = {
            runtime = "oci";
            oci.image = "oci-docker:example.invalid/pinned:12.0";
          };
          resource.incus_instance."validation-tools" = {
            config."oci.entrypoint" = "/tools/sops exec-env /persist/etc/sops/validation.yaml /app";
            device = [
              {
                name = "tools";
                type = "disk";
                properties = {
                  source = "oci-tools-sops";
                  path = "/tools";
                };
              }
            ];
          };
        }
        [
          ''incus_instance.validation-tools device "tools" must mount oci-tools-sops read-only (readonly = "true")''
          ''incus_instance.validation-tools must set config."environment.SOPS_AGE_KEY_FILE" to /persist/etc/sops/age.key''
        ];

  ociNames = [
    "bindery"
    "byparr"
    "decluttarr"
    "homepage"
    "immich-kiosk"
    "ntfy"
    "pinchflat"
    "silverbullet"
  ];

  typedOciNames = [
    "bindery"
    "byparr"
    "homepage"
    "ntfy"
    "pinchflat"
  ];

  untypedOciNames = [
    "decluttarr"
    "immich-kiosk"
    "silverbullet"
  ];

  legacyOptionFails =
    extra:
    let
      evaluated = evaluate [ extra ];
    in
    !(builtins.tryEval (builtins.deepSeq evaluated.config true)).success;

  ociContractWorkloads =
    (lib.evalModules {
      specialArgs = { inherit inputs lib; };
      modules = [
        {
          options = (import ../workloads/schema.nix { inherit lib; }) // {
            resource = lib.mkOption {
              default = { };
              type = lib.types.attrsOf lib.types.anything;
            };
          };
        }
        ../workloads/bindery
        ../workloads/byparr
        ../workloads/decluttarr
        ../workloads/homepage
        ../workloads/immich-kiosk
        ../workloads/ntfy
        ../workloads/pinchflat
        ../workloads/silverbullet
      ];
    }).config.workloads;

  ociMigrationAssertions =
    let
      baselineInstances = baseline.config.resource.incus_instance;
      tierNames = lib.concatLists (lib.attrValues baselineMeta.upgradeTiers);
      unitNames = builtins.attrNames baselineMeta.incusUnits;
    in
    expectEqual "OCI contract modules declare exactly the 8 OCI workloads"
      (builtins.attrNames ociContractWorkloads)
      ociNames
    ++ expectEqual "all 8 OCI contract entries use runtime oci and tiny1/lab-default" (builtins.filter (
      name:
      let
        w = ociContractWorkloads.${name};
      in
      w.runtime != "oci" || w.remote != "tiny1" || w.project != "lab-default"
    ) ociNames) [ ]
    ++ expectEqual "OCI contract entries set no tier or profile" (builtins.filter (
      name: ociContractWorkloads.${name}.tier != null || ociContractWorkloads.${name}.profile != null
    ) ociNames) [ ]
    ++ expectEqual "every production instance has contract metadata" (builtins.filter (
      name: !(baselineMeta.workloadMetadata ? ${name})
    ) (builtins.attrNames baselineInstances)) [ ]
    ++ expectEqual "OCI workloads report tofu activation in workloadMetadata" (builtins.filter (
      name: baselineMeta.workloadMetadata.${name}.activation != "tofu"
    ) ociNames) [ ]
    ++ expectEqual "OCI workloads have no closure unit" (builtins.filter (
      name: builtins.elem name unitNames
    ) ociNames) [ ]
    ++ expectEqual "OCI workloads are in no upgrade tier" (builtins.filter (
      name: builtins.elem name tierNames
    ) ociNames) [ ]
    ++ expectEqual "typed OCI instances set container type" (builtins.filter (
      name: (baselineInstances.${name}.type or null) != "container"
    ) typedOciNames) [ ]
    ++ expectEqual "untyped OCI instances omit type" (builtins.filter (
      name: baselineInstances.${name} ? type
    ) untypedOciNames) [ ]
    ++ expectEqual "OCI instances omit profiles and lifecycle" (builtins.filter (
      name: baselineInstances.${name} ? profiles || baselineInstances.${name} ? lifecycle
    ) ociNames) [ ]
    ++ expectEqual "legacyOptionFails accepts a valid module (control)" (legacyOptionFails {
      workloads."validation-control" = {
        runtime = "oci";
        oci.image = "oci-docker:example.invalid/pinned:6.0";
      };
    }) false
    ++ expectEqual "workloadPorts option is removed" (legacyOptionFails {
      workloadPorts.retired = [ { port = 12347; } ];
    }) true
    ++ expectEqual "workloadRoutes option is removed" (legacyOptionFails {
      workloadRoutes.retired.app.port = 12347;
    }) true
    ++ expectEqual "invalid oci.type rejected by schema" (legacyOptionFails {
      workloads."validation-oci-bad-type" = {
        runtime = "oci";
        oci = {
          image = "oci-docker:example.invalid/pinned:6.0";
          type = "vm";
        };
      };
    }) true;

  failures =
    (lib.concatLists validatorChecks)
    ++ integrationChecks
    ++ extraIntegrationAssertions
    ++ portRangeAssertionCheck
    ++ contractIntegrationAssertions
    ++ contractFailureAssertions
    ++ declarationFailureAssertions
    ++ ociMigrationAssertions;
in
if failures != [ ] then
  throw "workload-validation: ${lib.concatStringsSep "; " failures}"
else
  pkgs.runCommand "workload-validation-test" { } ''
    touch $out
  ''
