{
  config,
  ...
}:
let
  cacheProxyPort = 42000;
  cacheDir = "/var/lib/forgejo-cache";
in
{
  # Let job containers reach the runner's cache proxy at host.containers.internal.
  networking.firewall.interfaces."podman+".allowedTCPPorts = [ cacheProxyPort ];

  # Renovate's job container runs as the containerbase `ubuntu` user (uid
  # 12021), which needs to write its cache volume.
  systemd.tmpfiles.rules = [
    "d ${cacheDir}/renovate 0770 12021 root -"
    "R! ${cacheDir}/binary-cache - - - -"
    "D /var/lib/containers 0755 root root -"
  ];

  virtualisation.podman.enable = true;
  virtualisation.podman.autoPrune.enable = true;
  virtualisation.containers.storage.rootful.settings.storage.graphroot = "${cacheDir}/containers";

  systemd.services.podman-prune.serviceConfig.TimeoutStartSec = "5m";

  # dbus-broker can reload into an empty policy on this VM, denying podman's
  # StartTransientUnit calls and failing every job container. Manage cgroups
  # directly so podman never talks to systemd over the system bus.
  virtualisation.containers.containersConf.settings.engine.cgroup_manager = "cgroupfs";

  sops.defaultSopsFile = ./secrets/forgejo-docker-runner.yaml;
  sops.secrets.forgejo-docker-runner-token = { };

  services.forgejo-runner.instances.docker = {
    enable = true;

    settings = {
      runner = {
        capacity = 2;
        labels = [
          # Closest thing to a GitHub-hosted ubuntu runner (~550 MiB compressed)
          "ubuntu-latest:docker://ghcr.io/catthehacker/ubuntu:act-24.04"
        ];
      };

      server.connections.default = {
        url = "https://code.home.hyshka.com/";
        uuid = "f265f0e9-a15d-498b-ae84-9a54ad70e180";
      };

      container = {
        # Cap job containers. Keep the safe defaults for privileged/network.
        options = "--memory=3g --cpus=2";
        valid_volumes = [
          "${cacheDir}/renovate"
        ];
      };

      cache = {
        enabled = true;
        host = "host.containers.internal";
        proxy_port = cacheProxyPort;
      };
    };

    secrets.server.connections.default.token_url = config.sops.secrets.forgejo-docker-runner-token.path;
  };

  environment.persistence."/persist" = {
    directories = [
      "/var/lib/private/forgejo-runner"
    ];
  };

  system.healthcheck.command = ''
    fail() { echo "healthcheck: $*" >&2; exit 1; }
    ${config.systemd.package}/bin/systemctl is-active --quiet forgejo-runner-docker || fail "forgejo-runner-docker is not active"
    ${config.virtualisation.podman.package}/bin/podman info >/dev/null || fail "podman info failed"
  '';
}
