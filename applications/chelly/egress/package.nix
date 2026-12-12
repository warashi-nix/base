{
  lib,
  stdenvNoCC,
  makeWrapper,
  podman,
  python3,
  spec,
}:
stdenvNoCC.mkDerivation {
  pname = "chelly-egress";
  version = "0.1.0";

  src = ./.;

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [ python3 ];

  doCheck = true;

  checkPhase = ''
    runHook preCheck
    export TEST_TMPDIR="$TMPDIR/tests"
    mkdir -p "$TEST_TMPDIR"
    ${python3}/bin/python3 -m unittest discover -s tests -v
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 egress.py "$out/libexec/chelly-egress/egress.py"
    makeWrapper ${python3}/bin/python3 "$out/bin/chelly-egress-setup" \
      --add-flags "$out/libexec/chelly-egress/egress.py" \
      --set CHELLY_EGRESS_PODMAN ${lib.getExe podman} \
      --set CHELLY_EGRESS_SPEC ${spec}
    runHook postInstall
  '';

  passthru = { inherit spec; };

  meta = {
    description = "Set up the networks and the egress proxy that chelly agents run behind";
    mainProgram = "chelly-egress-setup";
    platforms = lib.platforms.all;
  };
}
