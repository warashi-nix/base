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
        # launchctl setenv の値は、launchd が macOS 標準の ssh-agent の socket を渡す GUI のアプリに届かない。
        # 環境変数は変えず、launchd が渡す socket のパスを 1Password の socket への symlink に差し替える。
        launchd.agents.ssh-auth-sock = {
          enable = true;
          config = {
            ProgramArguments = [
              "/bin/sh"
              "-c"
              ''/bin/ln -sf ${lib.escapeShellArg onePasswordSock} "$SSH_AUTH_SOCK"''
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
