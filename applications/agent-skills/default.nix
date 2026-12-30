{ config, lib, ... }:
let
  skills = {
    # keep-sorted start
    grilling = ./skills/grilling;
    # keep-sorted end
  };
in
{
  options.warashi.agent-skills.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi agent-skills configurations.";
  };

  config.warashi = lib.mkIf config.warashi.agent-skills.enable {
    claude = { inherit skills; };
    codex = { inherit skills; };
  };
}
