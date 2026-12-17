{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.chelly;
  dataDir = "${config.xdg.dataHome}/chelly";
  # Mac の /nix は VM に無いので、配布 bundle は git-ignore と同じく実体を置いて渡す。
  agentConfigPath = "${dataDir}/agent-config";
  # extraSettingsSources は秘密情報を含みうるので store の bundle には入れず、実体にだけ重ねる。
  agentClaudeSettings = "${agentConfigPath}/claude/settings.json";
  agentClaudeBase = "${agentConfigPath}/claude/settings.base.json";
  agentClaudeExtra = "${agentConfigPath}/claude/settings.extra.json";
  agentConfig = pkgs.linkFarm "chelly-agent-config" (
    optional (cfg.claudeBundle != null) {
      name = "claude";
      path = cfg.claudeBundle;
    }
    ++ [
      {
        name = "managed-settings/web.json";
        path = ./managed-settings-web.json;
      }
    ]
  );
  sessionMessaging = pkgs.callPackage ./session-messaging.nix { };
  buildHooks = import ./build-hooks.nix { inherit lib; };
  wrapperEnv = concatStrings (
    mapAttrsToList (name: value: "export ${name}=${escapeShellArg value}\n") cfg.wrapperEnv
  );
  script = pkgs.writeShellScriptBin "chelly" ''
    ${wrapperEnv}
    # XDG_CONFIG_HOME が無いと chelly は OS の既定 (macOS では ~/Library/Application Support) から
    # 設定を読む。launchd の service のように持たない環境からも xdg.configFile の設定を読ませる。
    export XDG_CONFIG_HOME="''${XDG_CONFIG_HOME:-${config.xdg.configHome}}"
    # 補完のたびに Podman machine へ問い合わせない。
    case "''${1:-}" in
      __complete | __completeNoDesc) ;;
      *) ${getExe sessionMessaging.anchor} ;;
    esac
    ${buildHooks.wrap cfg.buildHooks (getExe' cfg.package "chelly")}
  '';
  completions = pkgs.callPackage ./completions.nix { chelly = cfg.package; };
  wrapper = pkgs.symlinkJoin {
    name = "chelly-wrapper";
    paths = [
      script
      completions
    ];
    passthru = { inherit script completions; };
  };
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
    agentProfiles = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      internal = true;
      description = ''
        `chelly run --profile NAME` で選べる agent の profile と、その podman run 引数。
        default は --profile を付けない run が使う。どの profile にも agentPreRun が付く。
      '';
    };
    agentPreRun = mkOption {
      type = types.listOf (types.listOf types.str);
      default = [ ];
      internal = true;
      description = "agent の profile がコンテナの起動前に順に走らせるコマンド。";
    };
    wrapperEnv = mkOption {
      type = types.attrsOf types.str;
      default = { };
      internal = true;
      description = "Environment the chelly wrapper exports before anything calls podman.";
    };
    command = mkOption {
      type = types.str;
      readOnly = true;
      default = getExe script;
      description = "本人が打つ chelly と同じ設定 (wrapperEnv など) で chelly を呼ぶ入口。service から呼ぶ。";
    };
  };

  config = mkIf cfg.enable {
    sops.secrets.chelly-agent-dotenv = { };

    # 網の profile と managed settings の workspace は片方だけでは web にならない。
    programs.fish.shellAbbrs.chelly-web = "chelly run --profile web --workspace web";
    warashi.chelly = {
      agentProfiles = {
        default = [ ];
        # WebFetch と WebSearch を許す managed settings は workspaces.web で mount する。
        web = [ ];
      };
      settings.profiles =
        mapAttrs (_: runArgs: {
          run_args = runArgs;
          pre_run = cfg.agentPreRun;
        }) cfg.agentProfiles
        // {
          # handoff の clone 操作は stdin の bundle だけで済み、網が要らない。
          handoff.run_args = [ "--network=none" ];
        };
      # 重ねる設定は VM から見える bundle の実体から、agent が書き換えられないよう read-only で渡す。
      settings.workspaces.web.additional_mounts = [
        "${agentConfigPath}/managed-settings/web.json:/etc/claude-code/managed-settings.json:ro"
      ];
      # agent に見せるのは handoff の clone だけにし、本人の clone は cwd からも mount しない。
      settings.mount_cwd = mkDefault false;
      # clone はコンテナ内の ~/ghq に見せる。macOS の $HOME はここと違う。
      settings.handoff_ghq_root = mkDefault "/home/warashi/ghq";
      # modules/nixos/taskweb が guest でこの volume の clone を読む。
      settings.handoff_volume = mkDefault "chelly-handoff";
      settings.handoff_always = mapAttrsToList (ghq: id: "${ghq}/${id}") cfg.handoffRepos;
      settings.workdir = mkIf (cfg.handoffSessionRepo != null) (
        mkDefault "/home/warashi/ghq/${cfg.handoffSessionRepo}"
      );
      settings.additional_mounts = [
        # keep-sorted start
        # bundle は CHELLY_AGENT_CONFIG と同じ path で見せる。実体を bind mount しないと
        # entrypoint が黙って何も写さない。
        "${agentConfigPath}:${agentConfigPath}:ro"
        "claude-state:/home/warashi/.claude"
        # keep-sorted end
      ];
      runtime_options.podman.run = [
        "--env=CHELLY_AGENT_CONFIG=${agentConfigPath}"
        "--env=CLAUDE_CONFIG_DIR=/home/warashi/.claude"
      ]
      ++ sessionMessaging.runArgs;
      settings.init = sessionMessaging.settings.init;
    };

    home.packages = [ wrapper ];

    home.activation = {
      # linkFarm は store への symlink なので、VM から解決できるよう実体に展開する。
      # store の read-only mode を引き継ぐと次回の上書きで失敗するので mode は付け直す。
      # machine の init より前に mount 元を用意する。VM 起動時に無い source は共有できない。
      chelly-agent-config = hm.dag.entryBetween [ "podmanMachines" ] [ "writeBoundary" ] ''
        run ${pkgs.coreutils}/bin/rm -rf ${escapeShellArg agentConfigPath}
        run ${pkgs.coreutils}/bin/mkdir -p ${escapeShellArg dataDir}
        run ${pkgs.coreutils}/bin/cp -RL --no-preserve=mode ${agentConfig} ${escapeShellArg agentConfigPath}
        ${optionalString (cfg.claudeExtraSettings != null) ''
          # リダイレクトで新しく作るファイルは umask の mode になるので、書き込み先は 0600 で先に作る。
          run ${pkgs.coreutils}/bin/mv ${escapeShellArg agentClaudeSettings} ${escapeShellArg agentClaudeBase}
          run ${pkgs.coreutils}/bin/install -m 0600 /dev/null ${escapeShellArg agentClaudeExtra}
          run ${pkgs.coreutils}/bin/install -m 0600 /dev/null ${escapeShellArg agentClaudeSettings}
          run ${getExe cfg.claudeExtraSettings} >${escapeShellArg agentClaudeExtra}
          run ${getExe pkgs.jq} -s '.[0] * .[1]' ${escapeShellArg agentClaudeBase} ${escapeShellArg agentClaudeExtra} \
            > ${escapeShellArg agentClaudeSettings}
          run ${pkgs.coreutils}/bin/rm -f ${escapeShellArg agentClaudeBase} ${escapeShellArg agentClaudeExtra}
        ''}
      '';
    };
  };
}
