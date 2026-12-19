# guest の volume には上限が無いので、作り直せるものを定期的に消す。NixOS の
# virtualisation.podman.autoPrune は root の storage を見るので、本人の rootless の storage には効かない。
{ config, lib, ... }:
let
  cfg = config.warashi.chelly-vm;
  owner = config.warashi.username;
  volumes = config.home-manager.users.${owner}.warashi.chelly.cacheVolumes;
  # guest は UTC で動くので、本人の時刻で指す。
  zone = lib.optionalString (config.time.timeZone != null) " ${config.time.timeZone}";
in
{
  config = lib.mkIf cfg.enable {
    microvm.vms.chelly.config =
      { config, pkgs, ... }:
      let
        reclaim = pkgs.callPackage ./package.nix {
          podman = config.virtualisation.podman.package;
          inherit volumes;
        };
        service = mode: {
          description = "chelly VM の ${mode} を回収する";
          unitConfig.ConditionUser = owner;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe reclaim} ${mode}";
          };
        };
      in
      {
        # 溢れたときは本人が ssh で chelly-vm-reclaim all を呼び、volume の state を残して空ける。
        environment.systemPackages = [ reclaim ];

        systemd.user.services.chelly-vm-reclaim-images = service "images" // {
          startAt = "daily";
        };
        # cache を消すと次の起動で取り直すので、毎日は消さない。
        systemd.user.services.chelly-vm-reclaim-volumes = lib.recursiveUpdate (service "volumes") {
          startAt = "Mon 04:00${zone}";
          # agent が volume を使っている間は消せないので、空くまで待つ。
          serviceConfig = {
            Restart = "on-failure";
            RestartSec = "1h";
          };
        };
        systemd.user.timers.chelly-vm-reclaim-images.timerConfig.Persistent = true;
        systemd.user.timers.chelly-vm-reclaim-volumes.timerConfig.Persistent = true;
      };
  };
}
