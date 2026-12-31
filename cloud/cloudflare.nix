let
  cloudflare_zone_id = "850dbfc8a9012197b28e1a64475cc37e";
  domain = "hyshka.com";
in
{
  terraform.required_providers.cloudflare = {
    source = "cloudflare/cloudflare";
    version = "5.30.0";
  };
  provider.cloudflare = { };
  resource.cloudflare_dns_record.wildcard_home = {
    zone_id = cloudflare_zone_id;
    name = "*.home.${domain}";
    content = "100.116.243.20";
    comment = "tiny1 tailscale IP";
    type = "A";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.adguard_home = {
    zone_id = cloudflare_zone_id;
    name = "adguard.home.${domain}";
    content = "100.108.128.81";
    comment = "scadrial tailscale IP, takes precedences over wildcard";
    type = "A";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.auth_home = {
    zone_id = cloudflare_zone_id;
    name = "auth.home.${domain}";
    content = "100.108.128.81";
    comment = "scadrial tailscale IP, takes precedences over wildcard";
    type = "A";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.openchamber_home = {
    zone_id = cloudflare_zone_id;
    name = "openchamber.home.${domain}";
    content = "100.113.60.111";
    comment = "starship tailscale IP, takes precedence over wildcard";
    type = "A";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.ollama_home = {
    zone_id = cloudflare_zone_id;
    name = "ollama.home.${domain}";
    content = "100.113.60.111";
    comment = "starship tailscale IP, takes precedence over wildcard";
    type = "A";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.protonmail2_domainkey = {
    zone_id = cloudflare_zone_id;
    name = "protonmail2._domainkey.${domain}";
    content = "protonmail2.domainkey.dr2db5avv233yxi7t6wycyf4swhp3zn445bltaqwjodgcf7mkljua.domains.proton.ch";
    type = "CNAME";
    proxied = false;
    ttl = 1;
    settings = {
      flatten_cname = false;
    };
  };
  resource.cloudflare_dns_record.protonmail3_domainkey = {
    zone_id = cloudflare_zone_id;
    name = "protonmail3._domainkey.${domain}";
    content = "protonmail3.domainkey.dr2db5avv233yxi7t6wycyf4swhp3zn445bltaqwjodgcf7mkljua.domains.proton.ch";
    type = "CNAME";
    proxied = false;
    ttl = 1;
    settings = {
      flatten_cname = false;
    };
  };
  resource.cloudflare_dns_record.protonmail_domainkey = {
    zone_id = cloudflare_zone_id;
    name = "protonmail._domainkey.${domain}";
    content = "protonmail.domainkey.dr2db5avv233yxi7t6wycyf4swhp3zn445bltaqwjodgcf7mkljua.domains.proton.ch";
    type = "CNAME";
    proxied = false;
    ttl = 1;
    settings = {
      flatten_cname = false;
    };
  };
  resource.cloudflare_dns_record.mx_primary = {
    zone_id = cloudflare_zone_id;
    name = domain;
    content = "mail.protonmail.ch";
    priority = 10;
    type = "MX";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.mx_secondary = {
    zone_id = cloudflare_zone_id;
    name = domain;
    content = "mailsec.protonmail.ch";
    priority = 20;
    type = "MX";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.txt_spf = {
    zone_id = cloudflare_zone_id;
    name = domain;
    content = "\"v=spf1 include:_spf.protonmail.ch mx ~all\"";
    type = "TXT";
    proxied = false;
    ttl = 1;
  };
  resource.cloudflare_dns_record.txt_protonmail_verification = {
    zone_id = cloudflare_zone_id;
    name = domain;
    content = "\"protonmail-verification=8b3e22c58c5abde1c798114728f8b788e405ba92\"";
    type = "TXT";
    proxied = false;
    ttl = 1;
  };
}
