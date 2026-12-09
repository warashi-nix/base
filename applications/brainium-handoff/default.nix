{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.brainium-handoff;
  package = pkgs.callPackage ./package.nix { };
  notify = config.warashi.slack-notify.command;
in
{
  options.warashi.brainium-handoff = {
    enable = mkEnableOption "brainium の handoff の依頼の通知";
    repository = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/ghq/${config.warashi.brainium.repository}";
      defaultText = literalExpression ''"''${config.home.homeDirectory}/ghq/''${config.warashi.brainium.repository}"'';
      description = "本人の brainium の clone。";
    };
    name = mkOption {
      type = types.str;
      default = "brainium";
      description = "chelly-handoff の handoff 名。";
    };
  };

  config = mkIf cfg.enable {
    warashi.slack-notify.enable = true;
    warashi.locdog.targets.brainium-handoff = {
      watch_cmd = [
        (getExe package)
        cfg.repository
        cfg.name
      ];
      alert_cmd = notify;
      recovery_cmd = notify ++ [ "${cfg.name} の handoff の依頼はすべて取り込んだ" ];
      interval = "1m";
      # alert の stdin は直近で終わった失敗の stdout なので、threshold を interval より長くして、
      # 最初の alert までに失敗した check が 1 回は終わっているようにする。
      threshold = "90s";
      timeout = "30s";
      realert_interval = "1h";
    };
  };
}
