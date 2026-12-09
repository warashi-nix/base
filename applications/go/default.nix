{
  config,
  pkgs,
  lib,
  ...
}:
{
  options.warashi.go.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi go configurations.";
  };

  config = lib.mkIf config.warashi.go.enable {
    programs.go = {
      enable = true;
      package = pkgs.go_latest;
    };

    home = {
      sessionPath = [
        "${config.home.homeDirectory}/go/bin"
      ];
    };
  };
}
