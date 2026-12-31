{
  inputs,
  config,
  ...
}:
{
  imports = [
    inputs.sops-nix.homeManagerModule
  ];
  sops.age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";
}
