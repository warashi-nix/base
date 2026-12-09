{ config, lib, ... }:
{
  options.warashi.htop.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi htop configurations.";
  };

  config = lib.mkIf config.warashi.htop.enable {
    programs.htop = {
      enable = true;
    };
  };
}
