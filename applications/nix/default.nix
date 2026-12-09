{
  pkgs,
  config,
  lib,
  ...
}:
{
  options.warashi.nix.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi nix configurations.";
  };

  config = lib.mkIf config.warashi.nix.enable {
    home.packages = with pkgs; [
      nix-output-monitor
    ];

    programs = {
      nix-your-shell = {
        enable = true;
      };
    };
  };
}
