{
  config,
  pkgs,
  lib,
  ...
}:
let
  ov = lib.getExe' pkgs.ov "ov";
in
{
  config = lib.mkIf config.warashi.git.enable {
    programs = {
      delta = {
        enable = true;
        enableGitIntegration = true;
        options = {
          line-numbers = true;
          navigate = true;
          side-by-side = true;
          ov-diff = {
            pager = "${ov} --quit-if-one-screen --section-delimiter '^(commit|added:|removed:|renamed:|Δ)' --section-header --pattern '•'";
          };
          ov-log = {
            pager = "${ov} --quit-if-one-screen --section-delimiter '^commit' --section-header-num 3";
          };
        };
      };
    };
  };
}
