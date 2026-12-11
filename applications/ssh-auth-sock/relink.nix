{
  writeShellApplication,
  openssh,
  coreutils,
}:
writeShellApplication {
  name = "ssh-auth-sock-relink";
  runtimeInputs = [
    openssh
    coreutils
  ];
  text = ''
    shopt -s nullglob

    sock="$HOME/.ssh/ssh_auth_sock"

    alive() {
      [ -S "$1" ] || return 1
      # ssh-add は鍵ゼロのときも 1 を返すため、成功判定に $? -eq 0 は使わない。
      # agent へ接続できなかったときだけ 2 が返る。
      local rc=0
      SSH_AUTH_SOCK="$1" ssh-add -l >/dev/null 2>&1 || rc=$?
      [ "$rc" -ne 2 ]
    }

    if alive "$sock"; then
      exit 0
    fi

    # forwarded socket の置き場所は環境によって違うため、片方に決め打ちしない。
    # 疎通確認で弾くので、候補を広げても誤爆はしない。
    for candidate in "$HOME/.ssh/agent"/* /tmp/ssh-*/agent.* "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/rex/agent"/*/*; do
      [ -O "$candidate" ] || continue
      if alive "$candidate"; then
        ln -sfn "$candidate" "$sock"
        echo "relinked $sock -> $candidate"
        exit 0
      fi
    done

    echo "no live agent socket found; leaving $sock as is"
  '';
}
