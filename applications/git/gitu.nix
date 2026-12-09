{
  pkgs,
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.warashi.git.enable {
    home.packages = [
      pkgs.gitu
    ];
  };
}
