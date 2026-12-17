# tailnet に入れない Mac でも、volume の brainium の clone の task をその Mac のブラウザで見る。
# Mac には Linux の builder が無いので、taskweb は Podman machine のコンテナの中で brainium の
# flake.lock が固定する版を nix から取る。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.warashi) brainium chelly;
  clone = "${brainium.repository}/${chelly.handoffRepos.${brainium.repository}}";
  # chelly-prepare と同じく、nix は無ければ image の installer で専用の volume に入れる。
  inner = ''
    set -euo pipefail
    if ! command -v nix >/dev/null 2>&1; then
      /opt/nix-installer/install --no-daemon --no-channel-add --no-modify-profile >&2
    fi
    exec nix shell --accept-flake-config git+file:///brainium#brainium-tools \
      -c taskweb -C /brainium -addr 0.0.0.0:8080
  '';
  package = pkgs.writeShellApplication {
    name = "chelly-taskweb";
    runtimeInputs = [ chelly.podmanPackage ];
    text = ''
      port=''${1:-8080}
      echo "chelly-taskweb: http://127.0.0.1:$port/ で出す。Ctrl-C で止まる" >&2
      exec podman run --rm --interactive --tty --init --pull=never --userns=keep-id \
        --name=chelly-taskweb --publish="127.0.0.1:$port:8080" \
        --mount=type=volume,source=${lib.escapeShellArg chelly.settings.handoff_volume},destination=/brainium,subpath=${lib.escapeShellArg clone},ro \
        --volume=chelly-taskweb-nix:/nix \
        --entrypoint=bash chelly:latest -c ${lib.escapeShellArg inner}
    '';
  };
in
{
  config =
    lib.mkIf
      (
        chelly.enable
        && pkgs.stdenv.hostPlatform.isDarwin
        && brainium.repository != null
        && chelly.handoffRepos ? ${brainium.repository}
      )
      {
        home.packages = [ package ];
      };
}
