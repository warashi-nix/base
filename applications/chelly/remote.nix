# 本人の podman は host のまま使えるよう、containers.conf は書かず、専用入口 chelly から
# 呼ぶ podman にだけ接続先を渡す。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.warashi.chelly;
in
{
  options.warashi.chelly.remote = {
    uri = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "ssh://warashi@10.231.0.2/run/user/1000/podman/podman.sock";
      description = "ssh URI of the rootless podman socket in the chelly VM.";
    };
    identity = lib.mkOption {
      type = lib.types.str;
      description = "Private key the podman remote client uses to reach the chelly VM.";
    };
  };

  config = lib.mkIf (cfg.enable && !pkgs.stdenv.hostPlatform.isDarwin) {
    assertions = [
      {
        assertion = cfg.remote.uri != null;
        message = "warashi.chelly on Linux runs agents in the chelly VM; set warashi.chelly.remote.uri";
      }
    ];

    warashi.chelly = lib.mkIf (cfg.remote.uri != null) {
      wrapperEnv = {
        CONTAINER_HOST = cfg.remote.uri;
        CONTAINER_SSHKEY = cfg.remote.identity;
      };
      # guest の mem は各コンテナの --memory の合計より小さい。podman や sshd が OOM で落ちると
      # host から guest に入れなくなるので、agent を先に選ばせる。
      runtime_options.podman.run = [
        "--oom-score-adj=1000"
        # guest の / は tmpfs で、既定の journald は agent の出力を丸ごと guest のメモリに積む。
        # 会話は claude-state に残り、attach は log driver に依らず通る。
        "--log-driver=none"
        # --memory の 8G を超える分を guest の zram swap に逃がす。--memory と同じ値だと、
        # コンテナのページは 1 つも swap に出ない。
        "--memory-swap=12G"
      ];
    };
  };
}
