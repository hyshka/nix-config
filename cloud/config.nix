{
  imports = [
    ./b2.nix
    ./cloudflare.nix
    ./namecheap.nix
    ./tailscale.nix
  ];

  terraform.backend.s3 = {
    bucket = "nix-config-cloud";
    key = "cloud/terraform.tfstate";
    region = "us-east-1";
    endpoints.s3 = "http://tiny1.tail7dfc7.ts.net:8333";
    use_lockfile = true;
    use_path_style = true;
    skip_credentials_validation = true;
    skip_region_validation = true;
    skip_requesting_account_id = true;
    skip_metadata_api_check = true;
    skip_s3_checksum = true;
  };
}
