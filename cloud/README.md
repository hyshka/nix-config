# Cloud infrastructure

## OpenTofu

```sh
export TF_ENCRYPTION='{"key_provider":{"pbkdf2":{"tofu":{"passphrase":"xxx"}}},"method":{"aes_gcm":{"tofu":{"keys":"key_provider.pbkdf2.tofu"}}},"state":{"method":"method.aes_gcm.tofu"},"plan":{"method":"method.aes_gcm.tofu"}}'
```

## namecheap

- Registrar. Use Cloudflare for DNS.
- [Provider source](https://search.opentofu.org/provider/namecheap/namecheap/latest)

```sh
export NAMECHEAP_USER_NAME=xxx
export NAMECHEAP_API_USER=xxx
export NAMECHEAP_API_KEY=xxx
export TF_VAR_namecheap_registrant='{first_name="xxx",last_name="xxx",address1="xxx",city="xxx",state_province="xxx",postal_code="xxx",country="CA",phone="+1.xxx",email_address="xxx"}'
```

## cloudflare

- DNS records for hyshka.com.
- [Provider source](https://search.opentofu.org/provider/cloudflare/cloudflare/latest)

```sh
export CLOUDFLARE_API_TOKEN=xxx
```

## b2

- S3-compatible object storage buckets.
- [Provider source](https://search.opentofu.org/provider/backblaze/b2/latest)

```sh
export B2_APPLICATION_KEY=xxx
export B2_APPLICATION_KEY_ID=xxx
```

## tailscale

- Device tags and access policies.
- [Provider source](https://search.opentofu.org/provider/tailscale/tailscale/latest)
- [Policy file reference](https://tailscale.com/docs/reference/syntax/policy-file)

```sh
export TAILSCALE_OAUTH_CLIENT_ID=xxx
export TAILSCALE_OAUTH_CLIENT_SECRET=xxx
```

### Grants

- Users can access their own devices
- All members can access DNS
- Admins can access everything
- Allow groups to access web servers
- Allow hyshka and renee access to shares
- hyshka and renee can access Syncthing folders
- Allow game servers and game streaming services from starship.
  Sunshine, Steam Link, Doom
- Allow tiny1 to grab Prometheus metrics exporters
- SeaweedFS for control plane
- Allow tiny1 to grab Prometheus node exporter
- Admins can access control plan web UIs
- MQTT management port for photo frame
