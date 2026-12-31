# Custom packages, that can be defined similarly to ones from nixpkgs
# You can build them using 'nix build .#example' or (legacy) 'nix-build -A example'
{
  pkgs ? import <nixpkgs> { },
}:
{
  # example = pkgs.callPackage ./example { };
  adguard-exporter = pkgs.callPackage ./adguard-exporter { };
  caddy-cloudflare = pkgs.callPackage ./caddy-cloudflare { };
  memtest86plus-autosave = pkgs.callPackage ./memtest86plus-autosave { };
  snapraid-collector = pkgs.callPackage ./snapraid-collector { };
  uncomment = pkgs.callPackage ./uncomment { };
}
