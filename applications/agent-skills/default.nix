{ config, lib, ... }:
{
  options.warashi.agent-skills.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi agent-skills configurations.";
  };

  config = lib.mkIf config.warashi.agent-skills.enable {
    # agent-skills のバンドルはターゲット間で共通なため、Claude Code に配る skill だけを
    # 選ぶ経路として warashi.claude.skills を使う
    warashi.claude.skills = {
      # keep-sorted start
      pair-programming = ./skills/pair-programming;
      # keep-sorted end
    };

    programs.agent-skills = {
      enable = true;
      sources = {
        warashi = {
          path = ./skills;
        };
      };
      skills = {
        enableAll = [
          "warashi"
        ];
      };
      targets = {
        # keep-sorted start block=yes
        claude = {
          enable = false;
          structure = "copy-tree";
        };
        copilot = {
          enable = true;
          structure = "copy-tree";
        };
        # keep-sorted end
      };
    };
  };
}
