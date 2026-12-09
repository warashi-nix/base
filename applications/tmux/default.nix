{
  inputs,
  pkgs,
  lib,
  config,
  ...
}:
{
  options.warashi.tmux.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi tmux configurations.";
  };

  config = lib.mkIf config.warashi.tmux.enable {
    programs.tmux = {
      enable = true;
      shell = lib.getExe pkgs.fish;
      baseIndex = 1;
      clock24 = true;
      escapeTime = 0;
      keyMode = "vi";
      mouse = true;
      shortcut = "g";
      terminal = "tmux-256color";
      sensibleOnTop = false;
      extraConfig = ''
        ${builtins.readFile ./extra-config.tmux}

        bind C-w choose-tree -Z -F '#{?pane_format,#{pane_current_command} "#{pane_title}",#{?window_format,#{window_name}#{window_flags}#{?window_bell_flag, 🔔,},#{session_windows} windows#{?session_attached, (attached),}}}'

        set-hook -g client-light-theme "source-file ${./modus-operandi.tmux}"
        set-hook -g client-dark-theme "source-file ${./modus-vivendi.tmux}"
      '';
    };
  };
}
