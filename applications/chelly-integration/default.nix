{ config, lib, ... }:
let
  inherit (config.warashi) brainium claude codex;
in
{
  config = lib.mkMerge [
    (lib.mkIf claude.enable {
      warashi.chelly = {
        claudeBundle = claude.bundle;
        claudeExtraSettings = if claude.extraSettingsSources != [ ] then claude.extraSettings else null;
      };
    })
    (lib.mkIf codex.enable { warashi.chelly.codexBundle = codex.bundle; })
    (lib.mkIf (brainium.repository != null) {
      warashi.chelly = {
        # brainium に相当する別の repo を使うホストが mkForce 無しで差し替えられるようにする。
        handoffRepos.${brainium.repository} = lib.mkDefault "brainium";
        handoffSessionRepo = lib.mkDefault brainium.repository;
      };
    })
  ];
}
