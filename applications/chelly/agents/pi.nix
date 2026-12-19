# chelly の agent としての pi coding agent。設定の bundle、会話と認証を残す volume、疎通先を持つ。
{ config, lib, ... }:
with lib;
let
  cfg = config.warashi.chelly;
in
{
  options.warashi.chelly.piBundle = mkOption {
    type = types.nullOr types.package;
    default = null;
    description = "pi の agent directory に写す設定。";
  };

  config.warashi.chelly = mkIf cfg.enable {
    agentConfig = optionalAttrs (cfg.piBundle != null) { pi = cfg.piBundle; };
    # /login の認証 (auth.json) と会話を残す。
    settings.additional_mounts = [ "pi-state:/home/warashi/.pi/agent" ];
    # ChatGPT の sign in と、その token で呼ぶ API (openai は api.openai.com、openai-codex は chatgpt.com)。
    # 利用側が一括で差し替えられるよう、option の既定値と同じ優先度で足す。
    egress.allow.restricted = mkOptionDefault [
      "api.openai.com"
      "auth.openai.com"
      "chatgpt.com"
    ];
  };
}
