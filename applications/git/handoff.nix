{
  config,
  pkgs,
  lib,
  ...
}:
{
  options.warashi.git.handoffWorkspaces = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "Root where chelly-handoff places agent workspaces; null keeps the script's default.";
  };

  config = lib.mkIf config.warashi.git.enable {
    home.packages = [
      (pkgs.callPackage ./handoff/package.nix {
        workspaces = config.warashi.git.handoffWorkspaces;
      })
    ];
  };
}
