{
  lib,
  stdenvNoCC,
  bash,
  git,
  gnutar,
  makeWrapper,
  podman,
  python3,
  stateDirectory,
  workspaces,
  additionalMounts ? [ ],
  runArgs ? [ ],
  hostArgs ? [ ],
  npmTokenFile ? null,
  npmHost ? "npm.pkg.github.com",
  network ? {
    name = "chelly-prepare";
    setup = null;
    relayNetworks = [ ];
  },
  next,
}:
stdenvNoCC.mkDerivation {
  pname = "chelly-prepare";
  version = "0.1.0";

  src = ./.;

  nativeBuildInputs = [ makeWrapper ];
  nativeCheckInputs = [
    bash
    git
    gnutar
    python3
  ];

  doCheck = true;

  checkPhase = ''
    runHook preCheck
    export HOME="$TMPDIR/home"
    export TEST_TMPDIR="$TMPDIR/tests"
    mkdir -p "$HOME" "$TEST_TMPDIR"
    git config --global init.defaultBranch main
    ${python3}/bin/python3 -m unittest discover -s tests -v
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    install -Dm644 -t "$out/libexec/chelly-prepare" prepare.py collect.sh prepare.sh
    makeWrapper ${python3}/bin/python3 "$out/bin/chelly-prepare" \
      --add-flags "$out/libexec/chelly-prepare/prepare.py" \
      --set CHELLY_PREPARE_NEXT ${lib.escapeShellArg next} \
      --set CHELLY_PREPARE_PODMAN ${lib.getExe podman} \
      --set CHELLY_PREPARE_WORKSPACES ${lib.escapeShellArg workspaces} \
      --set CHELLY_PREPARE_STATE ${lib.escapeShellArg stateDirectory} \
      --set CHELLY_PREPARE_MOUNTS ${lib.escapeShellArg (lib.concatStringsSep "," additionalMounts)} \
      --set CHELLY_PREPARE_COLLECT "$out/libexec/chelly-prepare/collect.sh" \
      --set CHELLY_PREPARE_SCRIPT "$out/libexec/chelly-prepare/prepare.sh" \
      --set CHELLY_PREPARE_RUN_ARGS ${lib.escapeShellArg (lib.concatStringsSep "\n" runArgs)} \
      --set CHELLY_PREPARE_HOST_ARGS ${lib.escapeShellArg (lib.concatStringsSep "\n" hostArgs)} \
      --set CHELLY_PREPARE_NETWORK ${lib.escapeShellArg network.name} \
      --set CHELLY_PREPARE_RELAY_NETWORKS ${lib.escapeShellArg (lib.concatStringsSep "\n" network.relayNetworks)} \
      --set CHELLY_PREPARE_SETUP ${
        lib.escapeShellArg (if network.setup == null then "" else network.setup)
      } \
      ${lib.optionalString (npmTokenFile != null) ''
        --set CHELLY_PREPARE_NPM_TOKEN_FILE ${lib.escapeShellArg npmTokenFile} \
        --set CHELLY_PREPARE_NPM_HOST ${lib.escapeShellArg npmHost} \
      ''}
    runHook postInstall
  '';

  passthru = { inherit runArgs hostArgs; };

  meta = {
    description = "Prepare dependencies of the mounted clones in a separate container before chelly run";
    mainProgram = "chelly-prepare";
    platforms = lib.platforms.all;
  };
}
