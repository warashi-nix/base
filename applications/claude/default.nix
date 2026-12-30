{
  config,
  pkgs,
  lib,
  ...
}:
with lib;
let
  cfg = config.warashi.claude;
  jsonFormat = pkgs.formats.json { };
  # 既定値をまとめて mkDefault すると定義全体が捨てられて一部だけの上書きができなくなるため、葉ごとに mkDefault する
  mkDefaultRecursive = mapAttrsRecursive (_path: mkDefault);
  settingsFile = jsonFormat.generate "claude-settings-override.json" cfg.settings;
  memoryFile = pkgs.writeText "claude-memory.md" cfg.memory;
  # 最上位エージェントだけの指示は、subagent にも渡る CLAUDE.md ではなく output-style に置く
  outputStyles = pkgs.writeTextDir "grilling.md" (
    ''
      ---
      name: grilling
      description: 変更の背景と目的を掘り下げ、認識を合わせてから着手する。
      keep-coding-instructions: true
      ---

    ''
    + config.warashi.agent-instructions.grillingBody
    + "\n"
    + builtins.readFile ./top-level-instructions.md
  );
  # extraSettingsSources は host の runtime にある JSON なので含めない。
  bundle = pkgs.runCommand "claude-config-bundle" { } ''
    mkdir -p "$out/skills"
    ${optionalString (cfg.memory != "") ''cp ${memoryFile} "$out/CLAUDE.md"''}
    cp ${settingsFile} "$out/settings.json"
    cp -r ${outputStyles} "$out/output-styles"
    ${concatStringsSep "\n" (
      mapAttrsToList (name: path: ''cp -r ${path} "$out/skills/${name}"'') cfg.skills
    )}
  '';

  settingsPath = "${cfg.configDir}/settings.json";
  extraSettingsPath = "${cfg.configDir}/settings.extra.json";
  extraSettings = pkgs.callPackage ./extra-settings.nix { sources = cfg.extraSettingsSources; };
  hasExtraSettings = cfg.extraSettingsSources != [ ];

  mergeInputs = [
    settingsPath
    (toString settingsFile)
  ]
  ++ optional hasExtraSettings extraSettingsPath;
  mergeExpr = concatStringsSep " * " (imap0 (index: _: ".[${toString index}]") mergeInputs);
in
{
  options.warashi.claude = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Enable warashi Claude Code configurations.";
    };
    configDir = mkOption {
      type = types.str;
      default = "${config.home.homeDirectory}/.claude";
      description = "Directory for Claude Code configurations (CLAUDE_CONFIG_DIR).";
    };
    settings = mkOption {
      type = jsonFormat.type;
      default = { };
      description = ''
        Settings merged into $CLAUDE_CONFIG_DIR/settings.json.
        既定値は葉ごとに mkDefault されているため、必要な項目だけを上書きできる。
      '';
    };
    memory = mkOption {
      type = types.lines;
      default = "";
      description = ''
        Contents of $CLAUDE_CONFIG_DIR/CLAUDE.md.
        複数の定義は連結されるため、追記したい場合は mkAfter などを使う。
      '';
    };
    skills = mkOption {
      type = types.attrsOf types.path;
      default = { };
      description = ''
        $CLAUDE_CONFIG_DIR/skills 以下に配置する skill。名前がディレクトリ名になる。
      '';
    };
    bundle = mkOption {
      type = types.package;
      readOnly = true;
      description = ''
        CLAUDE.md、settings の override、output-styles、skills を束ねた store path。
        activation が configDir に書く生成物と同じもので、認証状態や履歴は含まない。
      '';
    };
    extraSettings = mkOption {
      type = types.package;
      readOnly = true;
      description = ''
        extraSettingsSources を順に重ねた JSON を標準出力に書く claude-extra-settings を含む package。
        optional でない source が無ければ失敗する。
      '';
    };
    extraSettingsSources = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            path = mkOption {
              type = types.str;
              description = "Path to a JSON file merged into settings.json.";
            };
            filter = mkOption {
              type = types.str;
              default = ".";
              description = "jq filter applied to the source before merging.";
            };
            optional = mkOption {
              type = types.bool;
              default = false;
              description = "Skip the source instead of failing when the file does not exist.";
            };
          };
        }
      );
      default = [ ];
      description = ''
        Additional JSON sources merged into $CLAUDE_CONFIG_DIR/settings.json.
        既存の settings.json、warashi.claude.settings の順に重ねたあと、このリストの順で上書きされる。
      '';
    };
  };

  config = mkIf cfg.enable {
    warashi.claude = {
      inherit bundle extraSettings;
      memory = config.warashi.agent-instructions.text;

      settings = mkDefaultRecursive {
        # keep-sorted start
        agentPushNotifEnabled = true;
        attribution = false;
        autoCompactEnabled = true;
        autoConnectIde = false;
        autoContinueAtUsageLimit = true;
        autoInstallIdeExtension = false;
        autoMemoryEnabled = false;
        autoScrollEnabled = true;
        awaySummaryEnabled = true;
        bashEditDiffEnabled = true;
        claudeInChromeDefaultEnabled = false;
        cleanupPeriodDays = 10000;
        copyFullResponse = false;
        disableBundledSkills = true;
        disableClaudeAiConnectors = true;
        disableDeepLinkRegistration = "disable";
        disableRemoteControl = true;
        effortLevel = "low";
        emojiCompletionEnabled = true;
        enableAllProjectMcpServers = false;
        enableArtifact = false;
        fastMode = false;
        feedbackSurveyRate = 0;
        idleCompaction = true;
        includeGitInstructions = false;
        isolatePeerMachines = false;
        language = "japanese";
        leftArrowOpensAgents = false;
        model = "haiku";
        outputStyle = "grilling";
        precomputeCompactionEnabled = false;
        preferredNotifChannel = "ghostty";
        prefersReducedMotion = true;
        promptCacheTtl = "1h";
        promptSuggestionEnabled = true;
        remoteControlAtStartup = false;
        respondToBashCommands = false;
        showClearContextOnPlanAccept = true;
        showNotificationPreviews = true;
        showTurnDuration = true;
        spinnerTipsEnabled = false;
        subagentPromptCacheTtl = "1h";
        syncClaudeAiPlugins = false;
        syncClaudeAiSkills = false;
        terminalProgressBarEnabled = true;
        theme = "auto";
        tui = "fullscreen";
        ultracode = false;
        useAutoModeDuringPlan = true;
        viewMode = "focus";
        # keep-sorted end
        # keep-sorted start block=yes
        enabledPlugins = {
          "gopls-lsp@claude-plugins-official" = true;
        };
        env = {
          # keep-sorted start
          CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR = "1";
          CLAUDE_CODE_ENABLE_TELEMETRY = "1";
          CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1";
          CLAUDE_CODE_EXPERIMENTAL_CODE_MODE = "1";
          CLAUDE_CODE_EXPERIMENTAL_MCP_EVENTS = "1";
          # keep-sorted end
        };
        permissions = {
          defaultMode = "auto";
        };
        statusLine = {
          type = "command";
          command = ''
            jq -r '
              def R:   "[0m";
              def AC:  "[36m";
              def RED: "[31m";
              def YEL: "[33m";
              def GRN: "[32m";

              def pcol($p; $hi; $mid): if $p>=$hi then RED elif $p>=$mid then YEL else GRN end;
              def cpct($p):  if $p==null then null else pcol($p; 90; 70) + "\($p|round)%" + R end;
              def cpctc($p): if $p==null then null else pcol($p; 70; 50) + "\($p|round)%" + R end;

              def money($c):
                if $c==null then null
                else (($c*100)|round) as $cents
                  | "$" + (($cents/100)|floor|tostring) + "." + (("0"+(($cents%100)|tostring))|.[-2:])
                end;
              def dur($ms):
                if $ms==null then null
                else (($ms/1000)|floor) as $s | "\(($s/60)|floor)m \($s%60)s"
                end;

              def tag($prefix; $v): if $v==null then null else $prefix + $v end;
              def joinclean($sep): map(select(.!=null and .!="")) | join($sep);

              ( .model.display_name? // null ) as $model |
              ( .effort.level? // null ) as $effort |
              ( if $model==null then null
                else AC + $model + R
                  + (if ($effort != null and $effort != "") then " "+$effort else "" end)
                end ) as $seg_model |

              ( (.workspace.repo | objects) // {} ) as $repo |
              ( if ($repo.owner!=null and $repo.name!=null) then "🌿 \($repo.owner)/\($repo.name)"
                elif (.worktree.branch? // null)!=null then "🌿 " + .worktree.branch
                elif (.workspace.git_worktree? // null)!=null then "🌿 " + .workspace.git_worktree
                else null end ) as $seg_repo |

              ( .agent.name? // null ) as $agent |
              ( .session_name? // null ) as $sess |
              ( .pr.number? // null ) as $pr |
              ( [ (if $agent!=null then "🤖 "+$agent else empty end),
                  ($sess // empty),
                  (if $pr!=null then "#\($pr)" else empty end) ]
                | if length>0 then join(" ") else null end ) as $seg_ctx |

              ( [ $seg_model, $seg_repo, $seg_ctx ] | joinclean("  ") ) as $line1 |

              ( tag("🧠 "; cpctc(.context_window.used_percentage? // null)) ) as $m_ctx |
              ( tag("💰 "; money(.cost.total_cost_usd? // null)) ) as $m_cost |
              ( tag("⏱️ ";  dur(.cost.total_duration_ms? // null)) ) as $m_dur |
              ( (.cost.total_lines_added? // null) as $add |
                (.cost.total_lines_removed? // null) as $rem |
                if ($add==null and $rem==null) then null else "+\($add//0)/-\($rem//0)" end ) as $m_diff |
              ( .rate_limits.five_hour.used_percentage? // null ) as $r5 |
              ( .rate_limits.seven_day.used_percentage? // null ) as $r7 |
              ( [ (if $r5!=null then "5h "+cpct($r5) else empty end),
                  (if $r7!=null then "7d "+cpct($r7) else empty end) ]
                | if length>0 then "📊 " + join(" ") else null end ) as $m_rate |

              ( [ $m_ctx, $m_cost, $m_dur, $m_diff, $m_rate ] | joinclean("  |  ") ) as $line2 |

              $line1 + "\n" + $line2
            ';
          '';
        };
        voice = {
          enabled = false;
        };
        # keep-sorted end
      };
    };

    home = {
      sessionVariables = {
        CLAUDE_CONFIG_DIR = cfg.configDir;
      };
      activation = {
        warashi-claude-code-configs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run mkdir -p ${escapeShellArg cfg.configDir}
          ${optionalString (cfg.memory != "") ''
            run ${lib.getExe pkgs.rsync} -a ${memoryFile} ${escapeShellArg "${cfg.configDir}/CLAUDE.md"}
          ''}

          run mkdir -p ${lib.escapeShellArg "${cfg.configDir}/output-styles"}
          run ${lib.getExe pkgs.rsync} -a ${outputStyles}/ ${lib.escapeShellArg "${cfg.configDir}/output-styles/"}

          ${concatStringsSep "\n" (
            mapAttrsToList (name: path: ''
              run mkdir -p ${escapeShellArg "${cfg.configDir}/skills/${name}"}
              run ${lib.getExe pkgs.rsync} -a --delete ${path}/ ${escapeShellArg "${cfg.configDir}/skills/${name}/"}
            '') cfg.skills
          )}

          if [ -f ${escapeShellArg settingsPath} ]; then
            run cp -af ${escapeShellArg settingsPath} ${escapeShellArg "${settingsPath}.backup"}
          else
            run echo '{}' > ${escapeShellArg settingsPath}
          fi
          ${optionalString hasExtraSettings ''
            run ${getExe extraSettings} > ${escapeShellArg extraSettingsPath}
          ''}
          run ${lib.getExe pkgs.jq} -s ${escapeShellArg mergeExpr} \
            ${concatMapStringsSep " \\\n  " escapeShellArg mergeInputs} \
            > ${escapeShellArg "${cfg.configDir}/settings.merged.json"}
          run mv ${escapeShellArg "${cfg.configDir}/settings.merged.json"} ${escapeShellArg settingsPath}
          ${optionalString hasExtraSettings ''
            run rm -f ${escapeShellArg extraSettingsPath}
          ''}
        '';
      };
    };
  };
}
