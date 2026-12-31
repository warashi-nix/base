# macOS には別ユーザーも sudo の入口も無いので、machine に共有するディレクトリを境界にする。
# VM に見せるのは ~/.local/share/chelly の実体だけで、home 全体・本人の ~/.claude・
# 本人の clone は共有しない。handoff の clone は VM の volume に置く。コンテナを
# 抜けて VM に入られても、届くのはその範囲に限る。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.warashi.chelly;
  dataDir = "${config.xdg.dataHome}/chelly";
  machine = "chelly";
  # inspect に失敗したときは止まっていると言わず、clone を読みに行った側で失敗させる。
  stopped = pkgs.writeShellApplication {
    name = "chelly-machine-stopped";
    runtimeInputs = [ cfg.podmanPackage ];
    text = ''
      state=$(podman machine inspect ${machine} --format '{{.State}}') || exit 1
      [ "$state" != running ]
    '';
  };
in
{
  options.warashi.chelly.stopped = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    internal = true;
    description = ''
      本人が止めていて handoff の clone に届かないときだけ 0 で終わるコマンド。
      監視はこれが 0 なら clone を読まない。null なら常に読む。
    '';
  };

  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
    warashi.chelly.stopped = lib.getExe stopped;
    # 未指定だと swap を含めて --memory の 2 倍まで使える。
    warashi.chelly.runtime_options.podman.run = [ "--memory-swap=8G" ];
    services.podman = {
      enable = true;
      package = cfg.podmanPackage;
      # 既定 machine は /Users を丸ごと共有するので、境界に反する。
      useDefaultMachine = false;
      # provider を containers.conf に書き、CONTAINERS_MACHINE_PROVIDER の export を不要にする。
      settings.containers.machine.provider = "applehv";
      machines.${machine} = {
        cpus = 4;
        memory = 8192;
        rootful = false;
        volumes = [
          "${dataDir}:${dataDir}"
        ];
        # watchdog は stop しても起動し直すので、起動・停止は本人の操作に残す。
        autoStart = false;
      };
    };
  };
}
