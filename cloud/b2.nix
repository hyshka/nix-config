{
  # https://search.opentofu.org/provider/backblaze/b2/latest
  terraform.required_providers.b2 = {
    source = "backblaze/b2";
    version = "0.15.0";
  };
  provider.b2 = { };
  resource.b2_bucket.bh_storage = {
    bucket_name = "bh-storage";
    bucket_type = "allPrivate";
  };
  resource.b2_bucket.storage_hyshka = {
    bucket_name = "storage-hyshka";
    bucket_type = "allPrivate";
  };
}
