{
  lib,
  stdenv,
  fetchzip,
  autoPatchelfHook,
}:

let
  version = "3.12.1";

  assets = {
    x86_64-linux = {
      triple = "x86_64-unknown-linux-gnu";
      hash = "sha256-KXDZwaXn7PxYtgTOywfmUzOgg6dCiDRdEm6Sc72oojY=";
    };
    aarch64-linux = {
      triple = "aarch64-unknown-linux-gnu";
      hash = "sha256-0BCYzUj4c61jusxjcrZRzszyrOoWyMvI3mHqRj2F8/Q=";
    };
  };

  system = stdenv.hostPlatform.system;
  asset = assets.${system} or (throw "uncomment: no prebuilt release for ${system}");
in
stdenv.mkDerivation {
  pname = "uncomment";
  inherit version;

  src = fetchzip {
    url = "https://github.com/polylint/uncomment/releases/download/v${version}/uncomment-${asset.triple}.tar.gz";
    stripRoot = false;
    inherit (asset) hash;
  };

  dontBuild = true;

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [ stdenv.cc.cc.lib ];

  installPhase = ''
    runHook preInstall
    install -Dm755 uncomment $out/bin/uncomment
    runHook postInstall
  '';

  meta = {
    description = "AST-based comment remover and comment linter";
    homepage = "https://github.com/polylint/uncomment";
    changelog = "https://github.com/polylint/uncomment/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = "uncomment";
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
