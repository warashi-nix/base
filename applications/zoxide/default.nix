{ config, lib, ... }:
{
  options.warashi.zoxide.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi zoxide configurations.";
  };

  config = lib.mkIf config.warashi.zoxide.enable {
    programs.zoxide = {
      enable = true;
      options = [ "--cmd j" ];
    };
  };
}
