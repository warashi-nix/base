# chelly の agent としての Codex CLI。設定の bundle、会話と認証を残す volume、疎通先を持つ。
{ config, lib, ... }:
with lib;
let
  cfg = config.warashi.chelly;
in
{
  options.warashi.chelly.codexBundle = mkOption {
    type = types.nullOr types.package;
    default = null;
    description = "Codex に配る設定。";
  };

  config.warashi.chelly = mkIf cfg.enable {
    agentConfig = optionalAttrs (cfg.codexBundle != null) { codex = cfg.codexBundle; };
    settings.additional_mounts = [
      # 認証 (auth.json) と会話を残す。
      "codex-state:/home/warashi/.codex"
    ]
    # ~/.codex/config.toml は Codex 自身が書き換えるので、配る設定は system の層に置く。
    ++ optional (
      cfg.codexBundle != null
    ) "${cfg.agentConfigPath}/codex/config.toml:/etc/codex/config.toml:ro";
    # ChatGPT の sign in と、その token で呼ぶ API。
    egress.allow.restricted = [
      "api.openai.com"
      "auth.openai.com"
      "chatgpt.com"
    ];
  };
}
