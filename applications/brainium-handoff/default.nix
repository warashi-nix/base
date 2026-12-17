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
  chelly = config.warashi.chelly;
  # service の PATH には podman が無いことがある。chelly は container_cmd を PATH から引く。
  # Mac の Podman machine は本人が起動・停止する。止まっている間は agent も動かず依頼は増えない
  # ので、check から起動せず正常とみなす。
  check = pkgs.writeShellScript "brainium-handoff-check" ''
    export PATH=${chelly.podmanPackage}/bin:$PATH
    ${optionalString pkgs.stdenv.hostPlatform.isDarwin ''
      state=$(podman machine inspect chelly --format '{{.State}}' 2>/dev/null) || state=
      [ "$state" = running ] || exit 0
    ''}
    exec ${getExe package} ${
      escapeShellArgs [
        chelly.command
        cfg.repository
        cfg.name
      ]
    }
  '';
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
      description = "chelly handoff の名前。";
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = chelly.enable;
        message = "warashi.brainium-handoff reads the handoff clone through chelly; enable warashi.chelly";
      }
    ];
    warashi.slack-notify.enable = true;
    warashi.locdog.targets.brainium-handoff = {
      watch_cmd = [ "${check}" ];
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
