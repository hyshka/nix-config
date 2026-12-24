{
  lib,
  pkgs,
  inputs,
  terranix,
}:
let
  evaluate =
    extraModules:
    terranix.lib.evalTerranixConfiguration {
      inherit pkgs;
      modules = [ ../workloads/config.nix ] ++ extraModules;
      extraArgs = { inherit inputs lib; };
    };

  identityViolationsFor =
    extraModules:
    map (a: a.message) (
      builtins.filter (a: lib.hasPrefix "identity: " a.message) (evaluate extraModules).assertions
    );

  instanceModule = name: attrs: {
    resource.incus_instance.${name} = attrs;
  };

  volumeModule = key: attrs: {
    resource.incus_storage_volume.${key} = attrs;
  };

  positiveCases = [
    {
      name = "current repository workloads";
      module = { };
    }
    {
      name = "media-arr allowed uid/gid subset with ranges and trailing newline";
      module = instanceModule "media-arr" {
        config."raw.idmap" = lib.mkForce "uid 274-274 274-274\ngid 13000-13000 13000-13000\n";
      };
    }
    {
      name = "immich split uid/gid equivalent of both 999 999";
      module = instanceModule "immich" {
        config."raw.idmap" = lib.mkForce "uid 999 999\ngid 999 999";
      };
    }
    {
      name = "bindery subset of allowed idmap and current oci ids";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "gid 13000 13000";
      };
    }
    {
      name = "immich-kiosk current 65532 oci identity";
      module = instanceModule "immich-kiosk" {
        config."oci.uid" = lib.mkForce "65532";
        config."oci.gid" = lib.mkForce "65532";
      };
    }
  ];

  negativeCases = [
    {
      name = "immich both 0 0 host root mapping";
      module = instanceModule "immich" {
        config."raw.idmap" = lib.mkForce "both 0 0";
      };
      match = [
        "immich"
        "host id 0"
      ];
    }
    {
      name = "bindery uid host 0 mapping";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 0 999";
      };
      match = [
        "bindery"
        "host id 0"
      ];
    }
    {
      name = "bindery gid host 0 mapping";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "gid 0 13000";
      };
      match = [
        "bindery"
        "host id 0"
      ];
    }
    {
      name = "immich container root id 0 mapping";
      module = instanceModule "immich" {
        config."raw.idmap" = lib.mkForce "both 999 0";
      };
      match = [
        "immich"
        "container id 0"
      ];
    }
    {
      name = "bindery host uid drawn from gid-only allowlist entry 13000";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 13000 13000";
      };
      match = [
        "bindery"
        "restricted.idmap.uid"
      ];
    }
    {
      name = "pinchflat gid 999 not in lab-default gid allowlist";
      module = instanceModule "pinchflat" {
        config."raw.idmap" = lib.mkForce "gid 999 999";
      };
      match = [
        "pinchflat"
        "restricted.idmap.gid"
      ];
    }
    {
      name = "jellyfin in lab-gpu cannot use lab-default uid 274";
      module = instanceModule "jellyfin" {
        config."raw.idmap" = lib.mkForce "uid 274 274";
      };
      match = [
        "jellyfin"
        "restricted.idmap.uid"
      ];
    }
    {
      name = "media-arr subuid-only id 1000 not in restricted.idmap.uid";
      module = instanceModule "media-arr" {
        config."raw.idmap" = lib.mkForce "uid 1000 1000";
      };
      match = [
        "media-arr"
        "restricted.idmap.uid"
      ];
    }
    {
      name = "bindery host-allowed uid 274 mapping not pinned for bindery";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 274 999";
      };
      match = [
        "bindery"
        "not allowed for workload"
      ];
    }
    {
      name = "immich both host 999 to unallowed container 1000";
      module = instanceModule "immich" {
        config."raw.idmap" = lib.mkForce "both 999 1000";
      };
      match = [
        "immich"
        "not allowed for workload"
      ];
    }
    {
      name = "raw.idmap missing container field";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 999";
      };
      match = [
        "bindery"
        "invalid line"
      ];
    }
    {
      name = "raw.idmap unknown kind";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "foo 999 999";
      };
      match = [
        "bindery"
        "invalid line"
      ];
    }
    {
      name = "raw.idmap non-numeric id";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid abc 999";
      };
      match = [
        "bindery"
        "invalid line"
      ];
    }
    {
      name = "raw.idmap reversed range";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 999-997 997-999";
      };
      match = [
        "bindery"
        "invalid line"
      ];
    }
    {
      name = "raw.idmap mismatched range sizes";
      module = instanceModule "bindery" {
        config."raw.idmap" = lib.mkForce "uid 999-1000 999-999";
      };
      match = [
        "bindery"
        "invalid line"
      ];
    }
    {
      name = "unknown workload cannot use even host-allowed raw.idmap";
      module = instanceModule "rogue-idmap" {
        project = "lab-default";
        remote = "tiny1";
        config."raw.idmap" = "uid 274 274";
      };
      match = [
        "rogue-idmap"
        "not allowed for workload"
      ];
    }
    {
      name = "default project has no host-owned idmap allowlist";
      module = instanceModule "default-project-idmap" {
        project = "default";
        remote = "tiny1";
        config."raw.idmap" = "uid 999 999";
      };
      match = [
        "default-project-idmap"
        "restricted.idmap"
      ];
    }
    {
      name = "immich-kiosk oci.uid 0";
      module = instanceModule "immich-kiosk" {
        config."oci.uid" = lib.mkForce "0";
      };
      match = [
        "immich-kiosk"
        "oci.uid"
      ];
    }
    {
      name = "immich-kiosk oci.gid 0";
      module = instanceModule "immich-kiosk" {
        config."oci.gid" = lib.mkForce "0";
      };
      match = [
        "immich-kiosk"
        "oci.gid"
      ];
    }
    {
      name = "immich-kiosk oci.uid not 65532";
      module = instanceModule "immich-kiosk" {
        config."oci.uid" = lib.mkForce "999";
      };
      match = [
        "immich-kiosk"
        "oci.uid"
      ];
    }
    {
      name = "bindery oci.uid cannot borrow pinchflat 998";
      module = instanceModule "bindery" {
        config."oci.uid" = lib.mkForce "998";
      };
      match = [
        "bindery"
        "oci.uid"
      ];
    }
    {
      name = "pinchflat oci.gid not from host uid subranges";
      module = instanceModule "pinchflat" {
        config."oci.gid" = lib.mkForce "999";
      };
      match = [
        "pinchflat"
        "oci.gid"
      ];
    }
    {
      name = "bindery oci.uid non-numeric";
      module = instanceModule "bindery" {
        config."oci.uid" = lib.mkForce "abc";
      };
      match = [
        "bindery"
        "oci.uid"
      ];
    }
    {
      name = "unknown workload oci ids rejected";
      module = instanceModule "rogue-oci" {
        project = "lab-default";
        config."oci.uid" = "999";
        config."oci.gid" = "13000";
      };
      match = [
        "rogue-oci"
        "oci.uid"
      ];
    }
    {
      name = "bindery-config initial.uid 0";
      module = volumeModule "bindery-config" {
        config."initial.uid" = lib.mkForce "0";
      };
      match = [
        "bindery-config"
        "initial.uid"
      ];
    }
    {
      name = "bindery-config initial.gid 0";
      module = volumeModule "bindery-config" {
        config."initial.gid" = lib.mkForce "0";
      };
      match = [
        "bindery-config"
        "initial.gid"
      ];
    }
    {
      name = "bindery-config initial.uid 998 not allowed for bindery";
      module = volumeModule "bindery-config" {
        config."initial.uid" = lib.mkForce "998";
      };
      match = [
        "bindery-config"
        "initial.uid"
      ];
    }
    {
      name = "pinchflat-config initial.gid unknown value";
      module = volumeModule "pinchflat-config" {
        config."initial.gid" = lib.mkForce "65532";
      };
      match = [
        "pinchflat-config"
        "initial.gid"
      ];
    }
    {
      name = "extra volume initial.uid rejected for attached workload";
      module = {
        resource.incus_storage_volume."rogue-initial-vol" = {
          pool = "default";
          project = "lab-default";
          config."initial.uid" = "65532";
          lifecycle.prevent_destroy = true;
        };
        resource.incus_instance.bindery.device = lib.mkAfter [
          {
            name = "rogue-initial";
            type = "disk";
            properties = {
              pool = "default";
              source = "rogue-initial-vol";
              path = "/mnt/rogue-initial";
            };
          }
        ];
      };
      match = [
        "rogue-initial-vol"
        "initial.uid"
      ];
    }
  ];

  baselineViolations = identityViolationsFor [ ];

  positiveFailures = lib.concatMap (
    case:
    let
      violations = identityViolationsFor [ case.module ];
    in
    lib.optional (
      violations != [ ]
    ) "positive ${case.name}: unexpected violations ${builtins.toJSON violations}"
  ) positiveCases;

  negativeFailures = lib.concatMap (
    case:
    let
      violations = identityViolationsFor [ case.module ];
      matchesAll = builtins.all (needle: lib.any (m: lib.hasInfix needle m) violations) case.match;
    in
    lib.optional (!matchesAll)
      "negative ${case.name}: expected violations matching ${builtins.toJSON case.match}, got ${builtins.toJSON violations}"
  ) negativeCases;

  failsClosedCases = [
    (instanceModule "immich" {
      config."raw.idmap" = lib.mkForce "both 0 0";
    })
    (instanceModule "immich-kiosk" {
      config."oci.uid" = lib.mkForce "0";
    })
  ];

  failsClosedFailures = lib.concatLists (
    lib.imap0 (
      index: module:
      lib.optional (builtins.tryEval (builtins.deepSeq (evaluate [ module ]).config true)).success
        "failsClosed case ${toString index}: invalid identity did not fail OpenTofu config evaluation"
    ) failsClosedCases
  );

  failures =
    lib.optional (
      baselineViolations != [ ]
    ) "baseline: current workloads produced identity violations ${builtins.toJSON baselineViolations}"
    ++ positiveFailures
    ++ negativeFailures
    ++ failsClosedFailures;
in
if failures != [ ] then
  throw "identity-allowlists: ${lib.concatStringsSep "; " failures}"
else
  pkgs.runCommand "identity-allowlists-test" { } ''
    touch $out
  ''
