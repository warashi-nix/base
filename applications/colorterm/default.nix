{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.warashi.colorterm.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi colorterm configurations.";
  };

  # Emacs は TTY の色数を emacsclient ではなく自身のプロセス環境の COLORTERM で決めるため、
  # 端末の外で起動する Emacs.app にも届くようログインのセッションに設定する。
  config = lib.mkIf (config.warashi.colorterm.enable && pkgs.stdenv.hostPlatform.isDarwin) {
    launchd.agents.colorterm = {
      enable = true;
      config = {
        ProgramArguments = [
          "/bin/launchctl"
          "setenv"
          "COLORTERM"
          "truecolor"
        ];
        RunAtLoad = true;
      };
    };
  };
}
