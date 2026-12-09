{
  pkgs,
  config,
  lib,
  ...
}:
{
  options.warashi.cloudflared.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi cloudflared configurations.";
  };

  config = lib.mkIf config.warashi.cloudflared.enable {
    home.packages = with pkgs; [
      cloudflared
    ];
  };
}
