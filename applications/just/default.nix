{
  pkgs,
  config,
  lib,
  ...
}:
{
  options.warashi.just.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi just configurations.";
  };

  config = lib.mkIf config.warashi.just.enable {
    home = {
      packages = [
        pkgs.just
      ];
    };
  };
}
