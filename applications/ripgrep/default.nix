{
  pkgs,
  config,
  lib,
  ...
}:
let
  rgfind = pkgs.writeShellApplication {
    name = "rgfind";
    text = ''
      rg -0 -l "$@" | xargs -0 readlink -f
    '';
  };
in
{
  options.warashi.ripgrep.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi ripgrep configurations.";
  };

  config = lib.mkIf config.warashi.ripgrep.enable {
    home.packages = [
      rgfind
    ];
    programs.ripgrep = {
      enable = true;
      arguments = [
        "--hidden"
        "--glob=!.git/"
      ];
    };
  };
}
