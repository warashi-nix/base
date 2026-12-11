{
  config,
  lib,
  pkgs,
  ...
}:
let
  onePasswordSock = "${config.home.homeDirectory}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock";
  relink = pkgs.callPackage ./relink.nix { };
in
{
  options.warashi.ssh-auth-sock.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi ssh-auth-sock configurations.";
  };

  config = lib.mkIf config.warashi.ssh-auth-sock.enable (
    lib.mkMerge [
      (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
        # GUI のアプリにも届けるため、shell の export ではなくログインのセッションに設定する。
        launchd.agents.ssh-auth-sock = {
          enable = true;
          config = {
            ProgramArguments = [
              "/bin/launchctl"
              "setenv"
              "SSH_AUTH_SOCK"
              onePasswordSock
            ];
            RunAtLoad = true;
          };
        };
      })
      (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        systemd.user.services.ssh-auth-sock-relink = {
          Unit = {
            Description = "Relink ssh_auth_sock to a live SSH agent socket";
          };
          Service = {
            Type = "oneshot";
            ExecStart = lib.getExe relink;
          };
        };

        systemd.user.timers.ssh-auth-sock-relink = {
          Unit = {
            Description = "Relink ssh_auth_sock to a live SSH agent socket";
          };
          Timer = {
            OnBootSec = "30s";
            OnUnitActiveSec = "30s";
          };
          Install = {
            WantedBy = [ "timers.target" ];
          };
        };
      })
    ]
  );
}
