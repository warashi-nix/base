{
  pkgs,
  inputs,
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.warashi.git.enable {
    home = {
      packages = [
        inputs.git-wit.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
    };
  };
}
