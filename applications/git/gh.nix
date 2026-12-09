{
  inputs,
  pkgs,
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.warashi.git.enable {
    programs.gh = {
      enable = true;
      gitCredentialHelper = {
        enable = true;
        hosts = [
          "https://github.com"
          "https://gist.github.com"
        ];
      };
      extensions = with pkgs; [
        gh-dash
        gh-poi
        gh-stack
      ];
    };
  };
}
