{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.warashi.rex.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi Rex configurations.";
  };

  # programs.rex.config で書かないのは、Rex の home-manager module を hosts も import していて、
  # 同じ module を二重に import すると option の宣言が衝突するため。
  config = lib.mkIf config.warashi.rex.enable {
    home.packages = [ (pkgs.callPackage ./promptpane.nix { }) ];
    xdg.configFile."rex/init.lua".source = ./init.lua;
  };
}
