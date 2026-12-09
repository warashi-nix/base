{
  pkgs,
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.warashi.git.enable {
    home.packages = [
      pkgs.ghq
    ];
    programs.git.settings.ghq = {
      user = "Warashi";
      root = [
        "~/ghq/"
      ];
    };
  };
}
