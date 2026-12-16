{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.warashi.chelly.enable {
    home.packages = [
      inputs.wharf.packages.${pkgs.stdenv.hostPlatform.system}.wharf
    ];
  };
}
