{
  pkgs,
  lib,
  config,
  ...
}:
let
  settings-overrides = (pkgs.formats.json { }).generate "copilot-settings-override.json" {
    # keep-sorted start
    beep = false;
    colorMode = "default";
    continueOnAutoMode = true;
    copyOnSelect = true;
    defaultPermissionMode = "assisted";
    experimental = false;
    includeCoAuthoredBy = true;
    mergeStrategy = "rebase";
    mouse = true;
    renderMarkdown = true;
    respectGitignore = false;
    stream = true;
    terminalProgress = true;
    theme = "auto";
    toolSearch = true;
    updateTerminalTitle = true;
    # keep-sorted end
    # keep-sorted start block=yes
    builtInAgents = {
      rubberDuck = true;
      rubberDuckAutoInvoke = true;
    };
    disabledSkills = [
      "customize-cloud-agent"
    ];
    footer = {
      # keep-sorted start
      showAgent = true;
      showAiUsed = true;
      showBranch = true;
      showCodeChanges = true;
      showContextWindow = true;
      showModelEffort = true;
      showQuota = true;
      showSandbox = true;
      showYolo = true;
      # keep-sorted end
    };
    ide = {
      autoConnect = false;
      openDiffOnEdit = false;
    };
    sandbox = {
      enabled = false;
    };
    tabs = {
      enabled = false;
    };
    # keep-sorted end
  };

  instructions = pkgs.writeText "copilot-instructions.md" (
    config.warashi.agent-instructions.text + builtins.readFile ./copilot-instructions.md
  );

  # 最上位エージェントだけの指示は、subagent にも渡る指示ファイルではなく custom agent に置く。
  # 補足は本文を「下の」で参照するので本文より前に置く。
  agents = pkgs.writeTextDir "grilling.agent.md" (
    ''
      ---
      name: grilling
      description: 変更の背景と目的を掘り下げ、認識を合わせてから着手する。
      ---

    ''
    + builtins.readFile ./top-level-instructions.md
    + "\n# Output Style: grilling\n\n"
    + config.warashi.agent-instructions.grillingBody
  );
in
{
  options.warashi.copilot.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable warashi copilot configurations.";
  };

  config.home = lib.mkIf config.warashi.copilot.enable {
    activation = {
      warashi-copilot-settings-merger = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        merge() {
        local f files=()
        for f in "$@"; do [[ -f $f ]] && files+=("$f"); done

        ${lib.getExe pkgs.jq} -n '
            def deep_merge($a; $b):
              if ($a | type == "object") and ($b | type == "object") then
                reduce ($b | keys_unsorted[]) as $k ($a; .[$k] = deep_merge($a[$k]; $b[$k]))
              elif ($a | type == "array") and ($b | type == "array") then
                ($a + $b) | unique
              else
                $b
              end;
            reduce inputs as $item ({}; deep_merge(.; $item))
          ' "''${files[@]}"
        }

        run cp -af ${instructions} ${config.home.homeDirectory}/.copilot/copilot-instructions.md
        run mkdir -p ${config.home.homeDirectory}/.copilot/agents
        run cp -f ${agents}/grilling.agent.md ${config.home.homeDirectory}/.copilot/agents/grilling.agent.md
        if [ -f ${config.home.homeDirectory}/.copilot/settings.json ]; then
        run cp -af ${config.home.homeDirectory}/.copilot/settings.json ${config.home.homeDirectory}/.copilot/settings.json.backup
        fi
        run merge ${config.home.homeDirectory}/.copilot/settings.json ${settings-overrides} > ${config.home.homeDirectory}/.copilot/settings.json.tmp
        run mv ${config.home.homeDirectory}/.copilot/settings.json.tmp ${config.home.homeDirectory}/.copilot/settings.json
      '';
    };
  };
}
