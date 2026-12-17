{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.taskweb;
  package = inputs.brainium-tools.packages.${pkgs.stdenv.hostPlatform.system}.taskweb-tailnet;
  owner = config.warashi.username;
  home = config.home-manager.users.${owner}.warashi;
  # clone は chelly VM の volume にあり host からは見えないので、service は guest で動かす。
  # 祖先の home は本人だけが辿れるので、clone だけを service の namespace の別の場所に見せる
  clone = "/run/taskweb/brainium";
  # guest の / は tmpfs なので、tailnet のノードの鍵は volume に置いて再起動をまたぐ
  state = "/home/.taskweb";
in
{
  options.warashi.taskweb = {
    enable = mkEnableOption "chelly VM の中で chelly handoff の brainium の clone を専用ユーザーで読み、tailnet の中だけに出す taskweb";
    hostname = mkOption {
      type = types.str;
      default = "taskweb";
      description = "tailnet でのホスト名。";
    };
    source = mkOption {
      type = types.str;
      default = "/home/${owner}/.local/share/containers/storage/volumes/${home.chelly.settings.handoff_volume}/_data/${home.brainium.repository}/${
        home.chelly.handoffRepos.${home.brainium.repository}
      }";
      defaultText = literalExpression ''"<podman の volume handoff_volume>/${repository}/${handoff ID}"'';
      description = "読む chelly handoff の clone の、guest での path。";
    };
    group = mkOption {
      type = types.str;
      default = "users";
      description = "guest で source を読める group。";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = config.warashi.chelly-vm.enable;
        message = "taskweb reads the brainium clone in the chelly VM; enable warashi.chelly-vm";
      }
    ];

    microvm.vms.chelly.config = {
      # guest の / は tmpfs で毎回作り直すので、volume の state の所有者とずれないよう id を固定する
      users.users.taskweb = {
        isSystemUser = true;
        uid = 400;
        group = "taskweb";
        extraGroups = [ cfg.group ];
      };
      users.groups.taskweb.gid = 400;
      # 初回の Tailscale の認証 URL は journal にしか出ず、guest の本人は sudo できない
      users.users.${owner}.extraGroups = [ "systemd-journal" ];
      systemd.tmpfiles.rules = [
        "d ${state} 0700 taskweb taskweb - -"
        "d /var/lib/taskweb 0700 taskweb taskweb - -"
      ];

      systemd.services.taskweb = {
        description = "brainium の task を tailnet に出す taskweb";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${getExe package} -C ${clone} -hostname ${cfg.hostname} -state-dir /var/lib/taskweb";
          User = "taskweb";
          RuntimeDirectory = "taskweb";
          BindPaths = [ "${state}:/var/lib/taskweb" ];
          # clone が無い間(chelly handoff remove の後)も起動を止めず、taskweb の失敗と再起動に任せる
          BindReadOnlyPaths = [ "-${cfg.source}:${clone}" ];
          # tmpfs は BindPaths で /home の中の state と clone だけを見せ、残りの home を隠す
          ProtectHome = "tmpfs";
          Restart = "on-failure";
          RestartSec = "30s";
        };
      };

      # bind は消された clone を掴み続けるので、作り直されたら bind し直す
      systemd.paths.taskweb-source = {
        wantedBy = [ "paths.target" ];
        pathConfig = {
          PathChanged = dirOf cfg.source;
          Unit = "taskweb-rebind.service";
        };
      };
      systemd.services.taskweb-rebind = {
        description = "作り直された brainium の clone を taskweb に bind し直す";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.systemd}/bin/systemctl try-restart taskweb.service";
        };
      };
    };
  };
}
