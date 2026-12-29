{
  terraform.required_providers.namecheap = {
    source = "namecheap/namecheap";
    version = "2.10.5";
  };
  provider.namecheap = { };
  variable.namecheap_registrant = {
    type = "object({ first_name = string, last_name = string, address1 = string, city = string, state_province = string, postal_code = string, country = string, phone = string, email_address = string })";
    sensitive = true;
    description = "Registrant contact for hyshka.com, supplied as TF_VAR_namecheap_registrant from .envrc.local.";
  };
  resource.namecheap_domain_records.hyshka-com = {
    domain = "hyshka.com";
    mode = "OVERWRITE";
    nameservers = [
      "dale.ns.cloudflare.com"
      "sima.ns.cloudflare.com"
    ];
  };
  resource.namecheap_domain_contacts.main = {
    domain = "hyshka.com";
    registrant = {
      first_name = "\${var.namecheap_registrant.first_name}";
      last_name = "\${var.namecheap_registrant.last_name}";
      address1 = "\${var.namecheap_registrant.address1}";
      city = "\${var.namecheap_registrant.city}";
      state_province = "\${var.namecheap_registrant.state_province}";
      postal_code = "\${var.namecheap_registrant.postal_code}";
      country = "\${var.namecheap_registrant.country}";
      phone = "\${var.namecheap_registrant.phone}";
      email_address = "\${var.namecheap_registrant.email_address}";
    };
  };
}
