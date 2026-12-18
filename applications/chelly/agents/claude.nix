# chelly の agent としての Claude Code。設定の bundle、会話と認証を残す volume、疎通先を持つ。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.chelly;
  inherit (cfg) agentConfigPath;
  # extraSettingsSources は秘密情報を含みうるので store の bundle には入れず、実体にだけ重ねる。
  settings = "${agentConfigPath}/claude/settings.json";
  settingsBase = "${agentConfigPath}/claude/settings.base.json";
  settingsExtra = "${agentConfigPath}/claude/settings.extra.json";
in
{
  options.warashi.chelly = {
    claudeBundle = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Claude Code configuration directory given to the agent.";
    };
    claudeExtraSettings = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Package whose main program prints settings to merge over the bundle's settings.json at activation.";
    };
  };

  config = mkIf cfg.enable {
    warashi.chelly = {
      agentConfig = {
        # WebFetch と WebSearch を許す managed settings。workspaces.web で mount する。
        "managed-settings/web.json" = ./claude-managed-settings-web.json;
      }
      // optionalAttrs (cfg.claudeBundle != null) { claude = cfg.claudeBundle; };
      # 重ねる設定は VM から見える bundle の実体から、agent が書き換えられないよう read-only で渡す。
      settings.workspaces.web.additional_mounts = [
        "${agentConfigPath}/managed-settings/web.json:/etc/claude-code/managed-settings.json:ro"
      ];
      settings.additional_mounts = [ "claude-state:/home/warashi/.claude" ];
      runtime_options.podman.run = [ "--env=CLAUDE_CONFIG_DIR=/home/warashi/.claude" ];
      # 利用側が一括で差し替えられるよう、option の既定値と同じ優先度で足す。
      egress.allow.restricted = mkOptionDefault [
        "api.anthropic.com"
        "claude.ai"
        "platform.claude.com"
      ];
    };

    home.activation.chelly-agent-config-claude = mkIf (cfg.claudeExtraSettings != null) (
      hm.dag.entryBetween [ "podmanMachines" ] [ "chelly-agent-config" ] ''
        # リダイレクトで新しく作るファイルは umask の mode になるので、書き込み先は 0600 で先に作る。
        run ${pkgs.coreutils}/bin/mv ${escapeShellArg settings} ${escapeShellArg settingsBase}
        run ${pkgs.coreutils}/bin/install -m 0600 /dev/null ${escapeShellArg settingsExtra}
        run ${pkgs.coreutils}/bin/install -m 0600 /dev/null ${escapeShellArg settings}
        run ${getExe cfg.claudeExtraSettings} >${escapeShellArg settingsExtra}
        run ${getExe pkgs.jq} -s '.[0] * .[1]' ${escapeShellArg settingsBase} ${escapeShellArg settingsExtra} \
          > ${escapeShellArg settings}
        run ${pkgs.coreutils}/bin/rm -f ${escapeShellArg settingsBase} ${escapeShellArg settingsExtra}
      ''
    );
  };
}
