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
  token = config.sops.secrets.taskweb-github-token.path;
  # GitHub の docs は PAT の username に token の持ち主を書く。持ち主は repo の owner とみなす
  owner = elemAt (splitString "/" config.warashi.brainium.repository) 1;
  # token を remote の URL や .git/config に書かず、取得のたびに secret のファイルから渡す
  credentialHelper = pkgs.writeShellScript "taskweb-credential" ''
    if [ "$1" = get ]; then
      echo username=${owner}
      printf 'password=%s\n' "$(cat ${token})"
    fi
  '';
  gitAuth = [
    "-c"
    "credential.helper="
    "-c"
    "credential.helper=${credentialHelper}"
  ];
  # セッションが書く clone を pull すると未 push のコミットとぶつかるので、
  # taskweb だけが読む clone を別に持ち、fast-forward だけで進める
  sync = pkgs.writeShellApplication {
    name = "taskweb-sync";
    runtimeInputs = [ pkgs.git ];
    text = ''
      if [ -d ${clone}/.git ]; then
        git ${escapeShellArgs gitAuth} -C ${clone} pull --ff-only --quiet
      else
        git ${escapeShellArgs gitAuth} clone --quiet ${cfg.remote} ${clone}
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
      default = "https://${config.warashi.brainium.repository}.git";
      defaultText = literalExpression ''"https://${config.warashi.brainium.repository}.git"'';
      description = "読む clone の取得元。sops の secret taskweb-github-token の fine-grained PAT で取得する。";
    };
  };

  config = mkIf cfg.enable {
    sops.secrets.taskweb-github-token = { };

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
