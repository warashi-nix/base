{ config, lib, ... }:
{
  options.warashi.fd.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi fd configurations.";
  };

  config = lib.mkIf config.warashi.fd.enable {
    programs.fd = {
      enable = true;
      extraOptions = [
        "--absolute-path"
      ];
    };
  };
}
