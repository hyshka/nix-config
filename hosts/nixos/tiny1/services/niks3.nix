{
  inputs,
  config,
  ...
}:
{
  imports = [ inputs.niks3.nixosModules.niks3 ];

  sops.secrets = {
    niks3-signing-key = {
      owner = "niks3";
      mode = "0400";
    };
    niks3-api-token = {
      owner = "niks3";
      mode = "0400";
    };
    niks3-s3-access-key = {
      owner = "niks3";
      mode = "0400";
    };
    niks3-s3-secret-key = {
      owner = "niks3";
      mode = "0400";
    };
  };

  services.niks3 = {
    enable = true;
    httpAddr = "0.0.0.0:5751";

    database.createLocally = true;

    s3 = {
      endpoint = "127.0.0.1:8333";
      publicUrl = "http://tiny1.tail7dfc7.ts.net:8333";
      bucket = "nix-cache";
      region = "us-east-1";
      useSSL = false;
      bucketLookup = "path";
      accessKeyFile = config.sops.secrets.niks3-s3-access-key.path;
      secretKeyFile = config.sops.secrets.niks3-s3-secret-key.path;
    };

    apiTokenFile = config.sops.secrets.niks3-api-token.path;
    signKeyFiles = [ config.sops.secrets.niks3-signing-key.path ];
    readProxy.enable = true;

    gc = {
      enable = true;
      olderThan = "24h";
      schedule = "*-*-* 03:30:00";
      randomizedDelaySec = 600;
    };
  };

  networking.firewall.interfaces = {
    tailscale0.allowedTCPPorts = [ 5751 ];
    incusbr0.allowedTCPPorts = [ 5751 ];
  };

  systemd.services.niks3 = {
    after = [ "sops-install-secrets.service" ];
    wants = [ "sops-install-secrets.service" ];
  };
}
