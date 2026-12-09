{
  pkgs,
  config,
  lib,
  ...
}:
{
  options.warashi.jq.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi jq configurations.";
  };

  config = lib.mkIf config.warashi.jq.enable {
    home.packages = with pkgs; [
      gojq
    ];
    programs.jq = {
      enable = true;
    };
  };
}
