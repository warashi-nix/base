{
  config,
  pkgs,
  lib,
  ...
}:
{
  config = lib.mkIf config.warashi.git.enable {
    home.packages = [
      (pkgs.callPackage ./handoff/package.nix {
        inherit (config.warashi.chelly) workspaces;
      })
    ];
  };
}
