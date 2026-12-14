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
  owner = config.users.users.${config.warashi.username};
  home = config.home-manager.users.${config.warashi.username}.warashi;
  # 祖先の作業領域は本人だけが辿れるので、clone だけを service の namespace の別の場所に見せる
  clone = "/run/taskweb/brainium";
in
{
  options.warashi.taskweb = {
    enable = mkEnableOption "chelly handoff の brainium の clone を専用ユーザーで読み、tailnet の中だけに出す taskweb";
    hostname = mkOption {
      type = types.str;
      default = "taskweb";
      description = "tailnet でのホスト名。";
    };
    source = mkOption {
      type = types.str;
      default = "${home.chelly.workspaces}/${home.brainium.repository}/${
        home.chelly.handoffRepos.${home.brainium.repository}
      }";
      defaultText = literalExpression ''"${workspaces}/${repository}/${handoff ID}"'';
      description = "読む chelly handoff の clone。";
    };
    group = mkOption {
      type = types.str;
      default = owner.group;
      defaultText = literalExpression "config.users.users.${config.warashi.username}.group";
      description = "source を読める group。";
    };
  };

  config = mkIf cfg.enable {
    systemd.services.taskweb = {
      description = "brainium の task を tailnet に出す taskweb";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = "${getExe package} -C ${clone} -hostname ${cfg.hostname} -state-dir /var/lib/taskweb";
        DynamicUser = true;
        SupplementaryGroups = [ cfg.group ];
        StateDirectory = "taskweb";
        RuntimeDirectory = "taskweb";
        # clone が無い間(chelly handoff remove の後)も起動を止めず、taskweb の失敗と再起動に任せる
        BindReadOnlyPaths = [ "-${cfg.source}:${clone}" ];
        ProtectHome = true;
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
}
