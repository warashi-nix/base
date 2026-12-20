# tailnet に入れない Mac でも、chelly run が作業を始める clone (brainium やそれに相当する repo)
# の task をその Mac のブラウザで見て、書く。
# Mac には Linux の builder が無いので、taskweb は Podman machine のコンテナの中で、その repo の
# flake が packages に出す brainium-tools を nix から取る。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  chelly = config.warashi.chelly;
  repo = chelly.handoffSessionRepo;
  clone = "${repo}/${chelly.handoffRepos.${repo}}";
  identity = config.programs.git.settings.user;
  # chelly-prepare と同じく、nix は無ければ image の installer で専用の volume に入れる。
  inner = ''
    set -euo pipefail
    if ! command -v nix >/dev/null 2>&1; then
      /opt/nix-installer/install --no-daemon --no-channel-add --no-modify-profile >&2
    fi
    exec nix shell --accept-flake-config git+file:///brainium#brainium-tools \
      -c taskweb -C /brainium -addr 0.0.0.0:8080 -tasklog tasklog
  '';
  package = pkgs.writeShellApplication {
    name = "chelly-taskweb";
    runtimeInputs = [ chelly.podmanPackage ];
    text = ''
      port=''${1:-8080}
      echo "chelly-taskweb: http://127.0.0.1:$port/ で出す。Ctrl-C で止まる" >&2
      exec podman run --rm --interactive --tty --init --pull=never --userns=keep-id \
        --name=chelly-taskweb --publish="127.0.0.1:$port:8080" \
        --mount=type=volume,source=${lib.escapeShellArg chelly.settings.handoff_volume},destination=/brainium,subpath=${lib.escapeShellArg clone} \
        ${
          lib.escapeShellArgs (
            lib.concatMap
              (role: [
                "--env=GIT_${role}_NAME=${identity.name}"
                "--env=GIT_${role}_EMAIL=${identity.email}"
              ])
              [
                "AUTHOR"
                "COMMITTER"
              ]
          )
        } \
        --volume=chelly-taskweb-nix:/nix \
        --entrypoint=bash chelly:latest -c ${lib.escapeShellArg inner}
    '';
  };
in
{
  config =
    lib.mkIf
      (
        chelly.enable && pkgs.stdenv.hostPlatform.isDarwin && repo != null && chelly.handoffRepos ? ${repo}
      )
      {
        home.packages = [ package ];
      };
}
