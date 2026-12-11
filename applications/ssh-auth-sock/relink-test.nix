{
  lib,
  callPackage,
  runCommand,
  openssh,
}:
let
  relink = callPackage ./relink.nix { };
in
runCommand "ssh-auth-sock-relink-check" { nativeBuildInputs = [ openssh ]; } ''
  relink=${lib.getExe relink}

  HOME=$(mktemp -d)
  XDG_RUNTIME_DIR=$(mktemp -d)
  export HOME XDG_RUNTIME_DIR
  mkdir "$HOME/.ssh"

  # Rex は接続ごとの agent をここに置く。
  rex="$XDG_RUNTIME_DIR/rex/agent/b956719a/t-ccc814c8908a"
  mkdir -p "$(dirname "$rex")"
  eval "$(ssh-agent -s -a "$rex")" >/dev/null
  trap 'ssh-agent -k >/dev/null' EXIT

  "$relink"
  test "$(readlink "$HOME/.ssh/ssh_auth_sock")" = "$rex"

  touch "$out"
''
