{ config, lib, ... }:
let
  inherit (config.warashi) brainium chelly claude;
in
{
  config = lib.mkMerge [
    { warashi.git.handoffWorkspaces = chelly.workspaces; }
    (lib.mkIf claude.enable {
      warashi.chelly = {
        claudeBundle = claude.bundle;
        claudeExtraSettings = if claude.extraSettingsSources != [ ] then claude.extraSettings else null;
      };
    })
    (lib.mkIf (brainium.repository != null) {
      warashi.chelly = {
        handoffRepos.${brainium.repository} = "brainium";
        handoffSessionRepo = brainium.repository;
      };
      warashi.emacs.agentelHandoffDirectory = "${chelly.workspaces}/${brainium.repository}/brainium/";
    })
  ];
}
