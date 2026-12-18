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
  inherit (cfg) agentConfigPath;
  agentConfig = pkgs.linkFarm "chelly-agent-config" (
    mapAttrsToList (name: path: { inherit name path; }) cfg.agentConfig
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
    agentConfig = mkOption {
      type = types.attrsOf types.path;
      default = { };
      internal = true;
      description = "agent に配る設定。名前は bundle の中の相対 path で、entrypoint が agent ごとの置き場へ写す。";
    };
    agentConfigPath = mkOption {
      type = types.str;
      readOnly = true;
      internal = true;
      # Mac の /nix は VM に無いので、配布 bundle は git-ignore と同じく実体を置いて渡す。
      default = "${dataDir}/agent-config";
      description = "agentConfig の実体を置く host の path。コンテナにも同じ path で見せる。";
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
        # keep-sorted end
      ];
      runtime_options.podman.run = [
        "--env=CHELLY_AGENT_CONFIG=${agentConfigPath}"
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
      '';
    };
  };
}
