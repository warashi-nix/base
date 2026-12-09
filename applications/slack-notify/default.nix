{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.slack-notify;
  package = pkgs.callPackage ./package.nix { };
in
{
  options.warashi.slack-notify = {
    enable = mkEnableOption "Slack の Incoming Webhook への通知コマンド";
    command = mkOption {
      type = types.listOf types.str;
      readOnly = true;
      default = [
        (getExe package)
        config.sops.secrets.slack-webhook-url.path
      ];
      description = ''
        通知コマンドの argv。続く引数か stdin を本文として送る。
        URL は sops の secret slack-webhook-url から読む。
      '';
    };
  };

  config = mkIf cfg.enable {
    sops.secrets.slack-webhook-url = { };
  };
}
