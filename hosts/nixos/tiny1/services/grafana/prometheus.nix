{ config, ... }:
let
  metricsCertificate = ../../../common/prometheus-metrics.crt;
in
{
  sops.secrets.incus-metrics-key = {
    owner = "prometheus";
    group = "prometheus";
    mode = "0400";
  };

  # https://wiki.nixos.org/wiki/Prometheus
  # https://github.com/Misterio77/nix-config/blob/692aca80fad823de5d39333a8ff10c271c1388f2/hosts/alcyone/services/prometheus.nix#L10
  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    retentionTime = "31d";
    # By default the check verifies also if all referenced paths exist.
    # This however cannot work if any of these paths refers to age/sops secrets as these files are created during the activation phase.
    # See: https://search.nixos.org/options?channel=24.05&show=services.prometheus.checkConfig&from=0&size=50&sort=relevance&type=packages&query=services.prometheus.checkConfig
    checkConfig = "syntax-only";

    scrapeConfigs = [
      # tiny1 exporters
      {
        job_name = "node";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.node.port}" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "smartctl";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.smartctl.port}" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "restic";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString config.services.prometheus.exporters.restic.port}" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "loki";
        static_configs = [
          {
            targets = [ "127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "syncthing";
        authorization.credentials_file = config.sops.secrets.syncthing_bearer_token.path;
        static_configs = [
          {
            targets = [ "127.0.0.1:8384" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "ntfy";
        static_configs = [
          {
            targets = [ "ntfy.incus:9091" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "caddy";
        static_configs = [
          {
            targets = [ "127.0.0.1:2019" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "immich_api";
        static_configs = [
          {
            targets = [ "immich.incus:8091" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "immich_microservices";
        static_configs = [
          {
            targets = [ "immich.incus:8092" ];
            labels.host = "tiny1";
          }
        ];
      }
      {
        job_name = "incus";
        metrics_path = "/1.0/metrics";
        scheme = "https";
        tls_config = {
          cert_file = "${metricsCertificate}";
          key_file = config.sops.secrets.incus-metrics-key.path;
          insecure_skip_verify = true;
        };
        static_configs = [
          {
            targets = [ "127.0.0.1:8444" ];
            labels.host = "tiny1";
          }
        ];
      }

      # starship exporters
      {
        job_name = "node-starship";
        static_configs = [
          {
            targets = [ "starship:${toString config.services.prometheus.exporters.node.port}" ];
            labels.host = "starship";
          }
        ];
      }
      {
        job_name = "smartctl-starship";
        static_configs = [
          {
            targets = [ "starship:${toString config.services.prometheus.exporters.smartctl.port}" ];
            labels.host = "starship";
          }
        ];
      }
      {
        job_name = "incus-starship";
        metrics_path = "/1.0/metrics";
        scheme = "https";
        tls_config = {
          cert_file = "${metricsCertificate}";
          key_file = config.sops.secrets.incus-metrics-key.path;
          insecure_skip_verify = true;
        };
        static_configs = [
          {
            targets = [ "starship:8444" ];
            labels.host = "starship";
          }
        ];
      }
      {
        job_name = "node-scadrial";
        static_configs = [
          {
            targets = [ "scadrial:9100" ];
            labels.host = "scadrial";
          }
        ];
      }
      {
        job_name = "adguard-scadrial";
        static_configs = [
          {
            targets = [ "scadrial:9618" ];
            labels.host = "scadrial";
          }
        ];
        metric_relabel_configs = [
          {
            source_labels = [ "__name__" ];
            regex = "adguard_queries_details.*|adguard_processing_time_.*|adguard_top_(queried|blocked)_domains.*";
            action = "drop";
          }
        ];
      }
    ];

    exporters = {
      node = {
        enable = true;
        listenAddress = "127.0.0.1";
        enabledCollectors = [ "systemd" ];
        extraFlags = [ "--collector.textfile.directory=/var/lib/prometheus-node-exporter-text-files" ];
      };
      smartctl = {
        enable = true;
        listenAddress = "127.0.0.1";
      };
      restic = {
        enable = true;
        listenAddress = "127.0.0.1";
        repository = config.services.restic.backups.hyshka.repository;
        passwordFile = config.sops.secrets.restic_password.path;
        environmentFile = config.sops.secrets.restic_environmentFile.path;
        group = "restic";
        refreshInterval = 60 * 60 * 6;
      };
    };
  };

  system.activationScripts.node-exporter-system-version = ''
    mkdir -pm 0775 /var/lib/prometheus-node-exporter-text-files
    (
      cd /var/lib/prometheus-node-exporter-text-files
      (
        echo -n "system_version ";
        readlink /nix/var/nix/profiles/system | cut -d- -f2
      ) > system-version.prom.next
      mv system-version.prom.next system-version.prom
    )
  '';
}
