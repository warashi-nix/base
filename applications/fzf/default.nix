{ config, lib, ... }:
{
  options.warashi.fzf.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi fzf configurations.";
  };

  config = lib.mkIf config.warashi.fzf.enable {
    programs.fzf = {
      enable = true;
      tmux.enableShellIntegration = true;
    };
  };
}
