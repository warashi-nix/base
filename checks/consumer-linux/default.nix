{ config, ... }:
let
  home = config.home-manager.users.${config.warashi.username};
in
{
  networking.hostName = "consumer-linux";
  warashi.sops.enable = false;
  users.allowNoPasswordLogin = true;
  boot.loader.grub.enable = false;
  fileSystems."/" = {
    device = "none";
    fsType = "tmpfs";
  };

  # 他の app が option を読む claude と、読まれない tmux を外せることを確かめる
  home-manager.users.${config.warashi.username}.warashi = {
    claude.enable = false;
    tmux.enable = false;
  };
  assertions = [
    {
      assertion = !(home.xdg.configFile ? "tmux/tmux.conf");
      message = "tmux を外しても tmux.conf が残っている";
    }
    {
      assertion = !(home.home.activation ? warashi-claude-code-configs);
      message = "claude を外しても Claude Code の設定が残っている";
    }
  ];
}
