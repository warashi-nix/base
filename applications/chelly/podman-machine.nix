# macOS には別ユーザーも sudo の入口も無いので、machine に共有するディレクトリを境界にする。
# VM に見せるのは専用領域と ~/.local/share/chelly の実体だけで、home 全体・本人の
# ~/.claude・~/.copilot・本人の clone は共有しない。コンテナを抜けて VM に入られても、
# 届くのはその範囲に限る。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.warashi.chelly;
  dataDir = "${config.xdg.dataHome}/chelly";
in
{
  config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
    services.podman = {
      enable = true;
      package = cfg.podmanPackage;
      # 既定 machine は /Users を丸ごと共有するので、境界に反する。
      useDefaultMachine = false;
      # provider を containers.conf に書き、CONTAINERS_MACHINE_PROVIDER の export を不要にする。
      settings.containers.machine.provider = "applehv";
      machines.chelly = {
        cpus = 4;
        memory = 8192;
        rootful = false;
        volumes = [
          "${cfg.workspaces}:${cfg.workspaces}"
          "${dataDir}:${dataDir}"
        ];
        # watchdog は stop しても起動し直すので、起動・停止は本人の操作に残す。
        autoStart = false;
      };
    };
  };
}
