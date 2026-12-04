{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule (finalAttrs: {
  pname = "adguard-exporter";
  version = "1.2.3";

  src = fetchFromGitHub {
    owner = "henrywhitaker3";
    repo = "adguard-exporter";
    rev = "v${finalAttrs.version}";
    hash = "sha256-li732Qge27+tkAufra2n6efCltzUfShOwoq2X5B5Q6E=";
  };

  vendorHash = "sha256-DDRjxJv/fPovi0bBAY+I007t1BnvhfnYpkVM/QxvTnA=";

  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "Prometheus exporter for AdGuard Home";
    homepage = "https://github.com/henrywhitaker3/adguard-exporter";
    changelog = "https://github.com/henrywhitaker3/adguard-exporter/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "adguard-exporter";
    platforms = lib.platforms.unix;
  };
})
