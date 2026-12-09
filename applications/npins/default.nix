{
  pkgs,
  config,
  lib,
  ...
}:
{
  options.warashi.npins.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi npins configurations.";
  };

  config = lib.mkIf config.warashi.npins.enable {
    home.packages = [
      pkgs.npins
    ];
  };
}
