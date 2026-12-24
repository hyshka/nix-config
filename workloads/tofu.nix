{ lib }:
let
  platform = import ../platform.nix;
  hostRegistry = import ../hosts/registry.nix;
  incusRemotes = lib.filterAttrs (_: host: host.incusRemote != null) hostRegistry;
in
{
  variable.base_image_files = {
    type = "map(object({ data_path = string, metadata_path = string }))";
    description = "Store paths of the built generic Incus base images, keyed by <system>/<kind>. Supplied by the flake apps, unset for validate.";
  };

  terraform.required_providers.incus = {
    source = "lxc/incus";
    version = "1.2.1";
  };

  terraform.backend.s3 = {
    inherit (platform.state) bucket;
    key = platform.state.key;
    region = "us-east-1";
    endpoints.s3 = platform.state.endpoint;
    use_lockfile = true;
    use_path_style = true;
    skip_credentials_validation = true;
    skip_region_validation = true;
    skip_requesting_account_id = true;
    skip_metadata_api_check = true;
    skip_s3_checksum = true;
  };

  provider.incus = {
    default_remote = "tiny1";
    generate_client_certificates = false;
    accept_remote_certificate = true;
    remote =
      lib.mapAttrsToList (name: host: {
        inherit name;
        address = host.incusRemote;
      }) incusRemotes
      ++ [
        {
          name = "images";
          address = "https://images.linuxcontainers.org";
          protocol = "simplestreams";
          public = true;
        }
        {
          name = "oci-docker";
          address = "https://docker.io";
          protocol = "oci";
          public = true;
        }
        {
          name = "oci-github";
          address = "https://ghcr.io";
          protocol = "oci";
          public = true;
        }
      ];
  };
}
