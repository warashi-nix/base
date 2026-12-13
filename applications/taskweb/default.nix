{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
with lib;
let
  cfg = config.warashi.taskweb;
  package = inputs.brainium-tools.packages.${pkgs.stdenv.hostPlatform.system}.taskweb-tailnet;
  clone = "${config.xdg.dataHome}/taskweb/brainium";
  stateDir = "${config.xdg.stateHome}/taskweb/tsnet";
  # GitHub が公開している host key。初回の接続で鍵を信じる形にしない
  knownHosts = pkgs.writeText "github-known-hosts" ''
    github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
  '';
  # セッションが書く clone を pull すると未 push のコミットとぶつかるので、
  # taskweb だけが読む clone を別に持ち、fast-forward だけで進める
  sync = pkgs.writeShellApplication {
    name = "taskweb-sync";
    runtimeInputs = [
      pkgs.git
      pkgs.openssh
    ];
    text = ''
      export GIT_SSH_COMMAND="ssh -i ${config.sops.secrets.taskweb-deploy-key.path} -o IdentitiesOnly=yes -o UserKnownHostsFile=${knownHosts}"
      if [ -d ${clone}/.git ]; then
        git -C ${clone} pull --ff-only --quiet
      else
        git clone --quiet ${cfg.remote} ${clone}
      fi
    '';
  };
in
{
  options.warashi.taskweb = {
    enable = mkEnableOption "brainium の task を tailnet の中だけに出す taskweb";
    hostname = mkOption {
      type = types.str;
      default = "taskweb";
      description = "tailnet でのホスト名。";
    };
    remote = mkOption {
      type = types.str;
      default = "ssh://git@${config.warashi.brainium.repository}.git";
      defaultText = literalExpression ''"ssh://git@${config.warashi.brainium.repository}.git"'';
      description = "読む clone の取得元。sops の secret taskweb-deploy-key の鍵で取得する。";
    };
  };

  config = mkIf cfg.enable {
    sops.secrets.taskweb-deploy-key = { };

    systemd.user.services.taskweb = {
      Unit = {
        Description = "brainium の task を tailnet に出す taskweb";
        After = [ "sops-nix.service" ];
      };
      Service = {
        ExecStartPre = getExe sync;
        ExecStart = "${getExe package} -C ${clone} -hostname ${cfg.hostname} -state-dir ${stateDir}";
        Restart = "on-failure";
        RestartSec = "30s";
      };
      Install.WantedBy = [ "default.target" ];
    };

    systemd.user.services.taskweb-sync = {
      Unit = {
        Description = "taskweb が読む brainium の clone を進める";
        After = [ "sops-nix.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = getExe sync;
      };
    };

    systemd.user.timers.taskweb-sync = {
      Unit.Description = "taskweb が読む brainium の clone を進める";
      Timer = {
        OnBootSec = "1m";
        OnUnitActiveSec = "5m";
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
