{ config, lib, ... }:
let
  inherit (config.warashi) brainium claude;
in
{
  imports = [ ./taskweb.nix ];

  config = lib.mkMerge [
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
    })
  ];
}
