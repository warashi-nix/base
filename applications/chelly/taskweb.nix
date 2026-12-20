# chelly run が作業を始める clone (brainium やそれに相当する repo) の task を、ブラウザで見て書く。
# clone は agent が書けるので、taskweb は本人の権限でなく、clone だけを見せたコンテナで動かす。
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  chelly = config.warashi.chelly;
  cfg = chelly.taskweb;
  repo = chelly.handoffSessionRepo;
  identity = config.programs.git.settings.user;
  # コンテナには本人の Git の設定が無い。tasklog のコミットの身元を渡す。
  cloneArgs = [
    "--mount=type=volume,source=${chelly.settings.handoff_volume},destination=/brainium,subpath=${repo}/${chelly.handoffRepos.${repo}}"
    "--env=GIT_AUTHOR_NAME=${identity.name}"
    "--env=GIT_AUTHOR_EMAIL=${identity.email}"
    "--env=GIT_COMMITTER_NAME=${identity.name}"
    "--env=GIT_COMMITTER_EMAIL=${identity.email}"
  ];

  # tailnet に入れない Mac では、その Mac の loopback に出す。
  # Mac には Linux の builder が無いので、Podman machine のコンテナの中で、その repo の
  # flake が packages に出す brainium-tools を nix から取る。
  # chelly-prepare と同じく、nix は無ければ image の installer で専用の volume に入れる。
  inner = ''
    set -euo pipefail
    if ! command -v nix >/dev/null 2>&1; then
      /opt/nix-installer/install --no-daemon --no-channel-add --no-modify-profile >&2
    fi
    exec nix shell --accept-flake-config git+file:///brainium#brainium-tools \
      -c taskweb -C /brainium -addr 0.0.0.0:8080 -tasklog tasklog
  '';
  launcher = pkgs.writeShellApplication {
    name = "chelly-taskweb";
    runtimeInputs = [ chelly.podmanPackage ];
    text = ''
      port=''${1:-8080}
      echo "chelly-taskweb: http://127.0.0.1:$port/ で出す。Ctrl-C で止まる" >&2
      exec podman run --rm --interactive --tty --init --pull=never --userns=keep-id \
        --name=chelly-taskweb --publish="127.0.0.1:$port:8080" \
        ${lib.escapeShellArgs cloneArgs} \
        --volume=chelly-taskweb-nix:/nix \
        --entrypoint=bash chelly:latest -c ${lib.escapeShellArg inner}
    '';
  };

  # Linux では chelly VM の podman に常駐させ、tailnet の中だけに出す。VM の NixOS に入れると、
  # taskweb を上げるたびに VM ごと再起動して agent のセッションが落ちる。
  tools = inputs.brainium-tools.packages.${pkgs.stdenv.hostPlatform.system};
  socket = "/run/taskweb/taskweb.sock";
  serve = pkgs.writeShellScript "chelly-taskweb-serve" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gitMinimal
        tools.brainium-tools
      ]
    }
    taskweb -C /brainium -addr unix:${socket} -tasklog tasklog &
    # mount は消された clone を掴み続けるので、消えたら終わって service に起動し直させる。
    while kill -0 $! 2>/dev/null && [ -d /brainium/.git ]; do
      sleep 30
    done
    kill $! 2>/dev/null
    exit 1
  '';
  image = pkgs.dockerTools.streamLayeredImage {
    name = "chelly-taskweb";
    contents = [ pkgs.dockerTools.caCertificates ];
    # tasklog は capture の時刻を、git はコミットの時刻を local time で書く。TZ だけでは、
    # zoneinfo が image に無いので git の時刻が UTC のまま残る。
    config.Env = [
      "HOME=/"
      "TZ=Asia/Tokyo"
      "TZDIR=${pkgs.tzdata}/share/zoneinfo"
    ];
    # store path はここに書いたものの閉包が image に入る。
    config.Labels.commands = "${serve} ${tools.taskweb-tailnet}";
  };
  ref = "localhost/${image.imageName}:${image.imageTag}";
  podman = lib.getExe chelly.podmanPackage;
  load = pkgs.writeShellScript "chelly-taskweb-load" ''
    ${podman} image exists ${ref} || ${image} | ${podman} load
  '';
  service = description: name: args: {
    Unit.Description = description;
    Service = {
      Environment = lib.mapAttrsToList (name: value: "${name}=${value}") chelly.wrapperEnv;
      ExecStartPre = "${load}";
      ExecStart = lib.escapeShellArgs (
        [
          podman
          "run"
          "--rm"
          "--replace"
          "--init"
          "--pull=never"
          "--userns=keep-id"
          # guest の / は tmpfs で、既定の journald は出力を guest のメモリに積む。
          # 出力は attach した podman を通して、この service の journal に残る。
          "--log-driver=none"
          "--name=${name}"
          "--volume=chelly-taskweb-socket:${dirOf socket}:U"
        ]
        ++ args
      );
      # VM が止まっている間と、clone が無い間 (chelly handoff remove の後) は失敗し続ける。
      Restart = "always";
      RestartSec = "30s";
    };
    Install.WantedBy = [ "default.target" ];
  };
in
{
  options.warashi.chelly.taskweb = {
    enable = lib.mkEnableOption "chelly VM の podman に常駐し、tailnet の中だけに出る taskweb";
    hostname = lib.mkOption {
      type = lib.types.str;
      default = "taskweb";
      description = "tailnet でのホスト名。";
    };
  };

  config = lib.mkIf (chelly.enable && repo != null && chelly.handoffRepos ? ${repo}) (
    lib.mkMerge [
      (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        home.packages = [ launcher ];
      })
      (lib.mkIf cfg.enable {
        # 画面からの書き込みは tasklog が clone で git を動かし、agent は clone の Git 設定を
        # 書ける。その git から tailnet のノードの鍵と網に届かないよう、鍵を持つ中継と
        # コンテナを分け、unix socket の volume だけを共有する。
        systemd.user.services.chelly-taskweb =
          service "chelly の clone の task を unix socket に出す taskweb" "chelly-taskweb"
            (
              [ "--network=none" ]
              ++ cloneArgs
              ++ [
                ref
                serve
              ]
            );
        systemd.user.services.chelly-taskweb-tailnet =
          service "taskweb を tailnet に出す中継" "chelly-taskweb-tailnet"
            [
              "--volume=chelly-taskweb-state:/var/lib/taskweb:U"
              ref
              (lib.getExe tools.taskweb-tailnet)
              "-upstream"
              socket
              "-hostname"
              cfg.hostname
              "-state-dir"
              "/var/lib/taskweb"
            ];
      })
    ]
  );
}
