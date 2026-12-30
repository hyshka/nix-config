let
  acl_config = {
    groups = {
      "group:media" = [
        "hyshka@github"
        "renee.c.mclachlan@gmail.com"
      ];
      "group:file-sharing" = [
        "hyshka@github"
        "renee.c.mclachlan@gmail.com"
      ];
    };
    ssh = [
      {
        action = "check";
        src = [ "autogroup:member" ];
        dst = [ "autogroup:self" ];
        users = [
          "autogroup:nonroot"
          "root"
        ];
      }
    ];
    hosts = {
      tiny1 = "100.116.243.20";
      starship = "100.113.60.111";
      scadrial = "100.108.128.81";
    };
    grants = [
      {
        src = [ "autogroup:member" ];
        dst = [ "autogroup:self" ];
        ip = [ "*" ];
      }
      {
        src = [ "autogroup:member" ];
        dst = [ "host:scadrial" ];
        ip = [ "udp:53" ];
      }
      {
        src = [ "autogroup:admin" ];
        dst = [ "*" ];
        ip = [ "*" ];
      }
      {
        src = [ "group:media" ];
        dst = [ "tag:web" ];
        ip = [
          "tcp:443"
          "tcp:80"
          "udp:443"
        ];
      }
      {
        src = [ "group:file-sharing" ];
        dst = [ "tag:samba" ];
        ip = [
          "tcp:139"
          "tcp:445"
          "udp:137-138"
        ];
      }
      {
        src = [
          "group:file-sharing"
          "tag:syncthing"
        ];
        dst = [
          "tag:syncthing"
          "group:file-sharing"
        ];
        ip = [
          "tcp:22000"
          "udp:22000"
        ];
      }
      {
        src = [ "tag:gaming" ];
        dst = [ "host:starship" ];
        ip = [
          "udp:10666"
          "tcp:47984-47990"
          "tcp:48010"
          "udp:47998-48000"
        ];
      }
      {
        src = [ "hyshka@github" ];
        dst = [ "host:starship" ];
        ip = [ "*" ];
      }
      {
        src = [ "host:tiny1" ];
        dst = [ "host:starship" ];
        ip = [
          "tcp:9100"
          "tcp:9633"
          "tcp:8444"
        ];
      }
      {
        src = [ "host:starship" ];
        dst = [ "host:tiny1" ];
        ip = [ "tcp:3030" ];
      }
      {
        src = [ "autogroup:admin" ];
        dst = [ "tag:s3" ];
        ip = [
          "tcp:8333"
          "tcp:9333"
        ];
      }
      {
        src = [ "host:tiny1" ];
        dst = [ "host:scadrial" ];
        ip = [
          "tcp:9100"
          "tcp:9618"
        ];
      }
      {
        src = [
          "autogroup:admin"
          "host:tiny1"
        ];
        dst = [ "host:scadrial" ];
        ip = [
          "tcp:443"
          "tcp:80"
          "udp:443"
        ];
      }
      {
        src = [ "autogroup:admin" ];
        dst = [ "host:tiny1" ];
        ip = [ "tcp:1883" ];
      }
    ];
    tagOwners = {
      "tag:web" = [ ];
      "tag:incus" = [ ];
      "tag:samba" = [ ];
      "tag:syncthing" = [ ];
      "tag:calibre" = [ ];
      "tag:gaming" = [ ];
      "tag:llm" = [ ];
      "tag:s3" = [ ];
    };
  };
in
{
  terraform.required_providers.tailscale = {
    source = "tailscale/tailscale";
    version = "0.30.0";
  };
  provider.tailscale = {
    tailnet = "TW1jQqhVA411CNTRL";
  };
  data.tailscale_device.tiny1 = {
    hostname = "tiny1";
    wait_for = "10s";
  };
  resource.tailscale_device_tags.tiny1_tags = {
    device_id = "\${data.tailscale_device.tiny1.node_id}";
    tags = [
      "tag:calibre"
      "tag:incus"
      "tag:s3"
      "tag:samba"
      "tag:syncthing"
      "tag:web"
    ];
  };
  resource.tailscale_acl.acl = {
    acl = builtins.toJSON acl_config;
  };
}
