# VM の網は vfkit から gvproxy を通って macOS 側の通常のソケットで出るので、記録を
# gvproxy に置けば VM の中から外せない。記録は VM に共有しない ~/Library/Logs に置く。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.chelly.egressLog;
  chellyCfg = config.warashi.chelly;
  gvproxy = pkgs.callPackage ./package.nix { inherit (cfg) logPath; };
  # build の通信は agent の通信と同じ VM の IP から出るので、build の期間を印で挟んで
  # 許可リストの候補から外せるようにする。時刻は egresslog と同じ UTC の秒。
  mark = event: ''
    printf '{"time":"%s","proto":"mark","event":"${event}"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>${escapeShellArg cfg.logPath}
  '';
in
{
  options.warashi.chelly.egressLog = {
    enable = mkEnableOption "Podman machine の外向き通信の宛先の記録";
    logPath = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/Library/Logs/chelly-egress.jsonl";
      description = "記録を追記するファイル。VM に共有する領域には置かない。";
    };
  };

  config = mkIf (chellyCfg.enable && cfg.enable) {
    assertions = [
      {
        assertion = pkgs.stdenv.hostPlatform.isDarwin;
        message = "warashi.chelly.egressLog は macOS の chelly 用";
      }
    ];

    warashi.chelly.podmanPackage = pkgs.podman.override { inherit gvproxy; };
    warashi.chelly.buildHooks = {
      before = mark "build-start";
      after = mark "build-end";
    };
  };
}
