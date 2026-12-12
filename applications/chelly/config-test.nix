{
  lib,
  runCommand,
  bash,
  coreutils,
  gawk,
  git,
  jq,
  nix,
  darwinPkgs,
  linuxPkgs,
  homeManagerLib,
  chellyModuleInputs,
  stdenv,
}:
let
  baseChellyHomeConfig = import ./test-home.nix {
    inherit homeManagerLib chellyModuleInputs;
  };
  chellyHomeConfig =
    args:
    baseChellyHomeConfig (
      args
      // {
        extraModules = (args.extraModules or [ ]) ++ [
          {
            warashi.chelly = {
              handoffRepos."github.com/example/notes" = "brainium";
              handoffSessionRepo = "github.com/example/notes";
            };
          }
        ];
      }
    );

  installsPackage =
    pname: home: lib.any (package: (package.pname or package.name or "") == pname) home.home.packages;
  installsPodman = installsPackage "podman";

  darwinChellyHome = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = ./test-mac-host.nix;
  };
  darwinChellyHomeWithExtraSettings = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = ./test-mac-host.nix;
    extraModules = [
      {
        warashi.chelly.claudeExtraSettings = darwinPkgs.writeShellScriptBin "claude-extra-settings" "echo '{}'";
      }
    ];
  };
  linuxChellyHome = chellyHomeConfig {
    pkgs = linuxPkgs;
    hostHomeModule = { };
  };
  darwinBareHome = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = { };
  };
  hasChelly = home: {
    package = installsPackage "chelly" home || installsPackage "chelly-wrapper" home;
    podman = installsPodman home;
    config = home.xdg.configFile ? "chelly/config.toml";
  };
  noChelly = {
    package = false;
    podman = false;
    config = false;
  };
  vmUri = "ssh://warashi@192.0.2.2/run/user/1000/podman/podman.sock";
  vmIdentity = "/home/warashi/.ssh/chelly-vm";
  linuxRemoteChellyHome = chellyHomeConfig {
    pkgs = linuxPkgs;
    hostHomeModule = {
      warashi.chelly = {
        enable = true;
        uid = 1000;
        gid = 100;
        remote = {
          uri = vmUri;
          identity = vmIdentity;
        };
      };
    };
  };
  darwinEgressSetup = darwinChellyHome.warashi.chelly.egress.package;
  # test-mac-host.nix は egress と prepare を有効にしている。egress の setup が network を作ってから準備する。
  darwinPreRun = [
    [ (lib.getExe darwinEgressSetup) ]
    [ (lib.getExe darwinChellyHome.warashi.chelly.prepare.package) ]
  ];
  # 生成した config.toml を本体に読ませ、key の綴りと profile の形を確かめる。
  linuxEgressChellyHome = chellyHomeConfig {
    pkgs = linuxPkgs;
    hostHomeModule = {
      warashi.chelly = {
        enable = true;
        uid = 1000;
        gid = 100;
        egress.enable = true;
        remote = {
          uri = vmUri;
          identity = vmIdentity;
        };
      };
    };
  };
  linuxChellyConfig = linuxEgressChellyHome.xdg.configFile."chelly/config.toml".source;
  linuxChelly = lib.getExe' linuxEgressChellyHome.warashi.chelly.package "chelly";
  findWrapper =
    home: lib.findFirst (package: (package.name or "") == "chelly-wrapper") null home.home.packages;
  # home-manager の config は assertion が落ちていると読んだ時点で throw する。
  evaluates = home: (builtins.tryEval home.warashi.chelly.enable).success;

  tests = lib.runTests {
    test-darwin-installs-podman-with-nix = {
      expr = installsPodman darwinChellyHome;
      expected = true;
    };
    # uid・gid のようにホストが渡す値が無いと動かないので、渡すホストだけが有効にする。
    test-home-has-no-chelly-by-default = {
      expr = {
        darwin = hasChelly darwinBareHome;
        linux = hasChelly linuxChellyHome;
      };
      expected = {
        darwin = noChelly;
        linux = noChelly;
      };
    };
    test-mac-dedicated-merges-downstream-handoff-repos = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = darwinPkgs;
            hostHomeModule = ./test-mac-host.nix;
            extraModules = [ { warashi.chelly.handoffRepos."github.com/acme/pkm" = "main"; } ];
          };
        in
        lib.filter (lib.hasInfix ":/home/warashi/ghq/") home.warashi.chelly.settings.additional_mounts;
      expected = [
        "/Users/warashi/chelly-workspaces/github.com/acme/pkm/main:/home/warashi/ghq/github.com/acme/pkm"
        "/Users/warashi/chelly-workspaces/github.com/example/notes/brainium:/home/warashi/ghq/github.com/example/notes"
      ];
    };
    # 秘密情報を含む extraSettingsSources は store の bundle に入れず、activation で
    # 実体の settings.json にだけ重ね、本人以外に読ませない。
    test-mac-dedicated-merges-extra-settings-on-activation = {
      expr =
        let
          inherit (darwinChellyHomeWithExtraSettings) warashi home;
          data = home.activation.chelly-agent-config.data;
          settings = "${home.homeDirectory}/.local/share/chelly/agent-config/claude/settings.json";
        in
        {
          runsScript = lib.hasInfix (builtins.unsafeDiscardStringContext (lib.getExe warashi.chelly.claudeExtraSettings)) data;
          restricts = lib.hasInfix "install -m 0600 /dev/null ${settings}" data;
          withoutSources = lib.hasInfix "claude-extra-settings" darwinChellyHome.home.activation.chelly-agent-config.data;
        };
      expected = {
        runsScript = true;
        restricts = true;
        withoutSources = false;
      };
    };
    # 本体の chelly を入れると wrapper と bin/chelly がぶつかるので、wrapper だけを入れる。
    test-mac-dedicated-installs-chelly-wrapper = {
      expr = {
        wrapper = installsPackage "chelly-wrapper" darwinChellyHome;
        upstream = lib.any (package: (package.pname or "") == "chelly") darwinChellyHome.home.packages;
        chellyAgent = installsPackage "chelly-agent" darwinChellyHome;
        workspaces = darwinChellyHome.warashi.chelly.workspaces;
      };
      expected = {
        wrapper = true;
        upstream = false;
        chellyAgent = false;
        workspaces = "/Users/warashi/chelly-workspaces";
      };
    };
    # chelly handoff remove は clone とその親を消すので、NixOS の runner と同じく
    # wrapper が起動のたびに用意しないと次の switch まで起動できなくなる。
    test-mac-dedicated-wrapper-recreates-handoff-mount-sources = {
      expr =
        let
          wrapper = lib.findFirst (
            package: (package.name or "") == "chelly-wrapper"
          ) null darwinChellyHome.home.packages;
        in
        wrapper != null
        && lib.hasInfix "mkdir -p -- /Users/warashi/chelly-workspaces /Users/warashi/chelly-workspaces/github.com/example/notes/brainium" wrapper.script.text;
      expected = true;
    };
    # profile・workspace・handoff の clone の集め方は chelly 本体が設定から行うので、wrapper は
    # 本体をそのまま起動する。
    test-mac-dedicated-passes-handoff-and-workspaces-as-settings = {
      expr =
        let
          inherit (darwinChellyHome.warashi.chelly) settings package;
        in
        {
          exec = lib.hasInfix (builtins.unsafeDiscardStringContext "exec ${lib.getExe' package "chelly"} \"$@\"") (findWrapper darwinChellyHome)
          .script.text;
          inherit (settings) handoff_root handoff_ghq_root handoff_session_directory;
          web = settings.workspaces.web.additional_mounts;
          handoff = settings.profiles.handoff.run_args;
        };
      expected = {
        exec = true;
        handoff_root = "/Users/warashi/chelly-workspaces";
        handoff_ghq_root = "/home/warashi/ghq";
        handoff_session_directory = "/Users/warashi/chelly-workspaces/github.com/example/notes/brainium";
        web = [
          "/Users/warashi/.local/share/chelly/agent-config/managed-settings/web.json:/etc/claude-code/managed-settings.json:ro"
        ];
        handoff = [ "--network=none" ];
      };
    };
    test-dedicated-starts-chelly-without-preparation-by-default = {
      expr = {
        preRun = linuxRemoteChellyHome.warashi.chelly.settings.profiles.default.pre_run;
        cache = lib.filter (lib.hasInfix "chelly-prepare") linuxRemoteChellyHome.warashi.chelly.settings.additional_mounts;
      };
      expected = {
        preRun = [ ];
        cache = [ ];
      };
    };
    # 準備は agent の profile の pre_run で走り、agent には準備の cache だけを read-only で見せる。
    # clone の網を使う handoff の profile では走らせない。
    test-mac-dedicated-prepares-before-chelly-when-enabled = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = darwinPkgs;
            hostHomeModule = ./test-mac-host.nix;
            extraModules = [ { warashi.chelly.prepare.enable = true; } ];
          };
          inherit (home.warashi.chelly) settings runtime_options;
          inherit (home.warashi.chelly.prepare) package;
        in
        {
          preRun = lib.mapAttrs (_: profile: profile.pre_run or [ ]) settings.profiles;
          cache = lib.filter (lib.hasInfix "chelly-prepare") settings.additional_mounts;
          env = lib.filter (lib.hasPrefix "--env=CHELLY_PREPARE_") runtime_options.podman.run;
          agentState = lib.filter (
            arg:
            lib.hasInfix "claude-state" arg || lib.hasPrefix "--env-file" arg || lib.hasInfix "workspaces" arg
          ) package.runArgs;
        };
      expected = {
        preRun = {
          default = darwinPreRun;
          handoff = [ ];
          restricted = darwinPreRun;
          web = darwinPreRun;
        };
        cache = [ "chelly-prepare-cache:/home/warashi/.cache/chelly-prepare:ro" ];
        env = [ "--env=CHELLY_PREPARE_CACHE=/home/warashi/.cache/chelly-prepare" ];
        agentState = [ ];
      };
    };
    # 準備も agent と同じく chelly-go-proxy から private な Go module を取る。
    test-mac-prepare-fetches-private-go-modules-through-go-proxy = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = darwinPkgs;
            hostHomeModule = ./test-mac-host.nix;
            extraModules = [
              {
                warashi.chelly.prepare.enable = true;
                warashi.chelly.goProxy.allow = [ "github.com/acme/private" ];
              }
            ];
          };
        in
        lib.filter (lib.hasPrefix "--env=GO") home.warashi.chelly.prepare.package.runArgs;
      expected = [
        "--env=GONOSUMDB=github.com/acme/private"
        "--env=GOPROXY=http://host.containers.internal:3140,https://proxy.golang.org"
      ];
    };
    # token は中継を立てる入口にだけ path で渡し、image と準備の run 引数には載せない。
    test-mac-prepare-relays-private-npm-registry-and-fetches-images = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = darwinPkgs;
            hostHomeModule = ./test-mac-host.nix;
            extraModules = [
              {
                warashi.chelly.prepare = {
                  enable = true;
                  npmRegistry.tokenFile = "/run/secrets/npm-token";
                  images = [
                    "docker.io/library/postgres:17"
                    "ghcr.io/acme/tool:1"
                  ];
                };
              }
            ];
          };
          inherit (home.warashi.chelly.prepare) package;
        in
        {
          token = lib.hasInfix "CHELLY_PREPARE_NPM_TOKEN_FILE /run/secrets/npm-token" package.installPhase;
          runArgs = lib.filter (lib.hasInfix "npm-token") package.runArgs;
          images = lib.filter (lib.hasPrefix "--env=CHELLY_PREPARE_IMAGES=") package.runArgs;
        };
      expected = {
        token = true;
        runArgs = [ ];
        images = [ "--env=CHELLY_PREPARE_IMAGES=docker.io/library/postgres:17 ghcr.io/acme/tool:1" ];
      };
    };
    test-linux-prepare-keeps-guest-memory-like-agents = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = linuxPkgs;
            hostHomeModule = {
              warashi.chelly = {
                enable = true;
                uid = 1000;
                gid = 100;
                prepare.enable = true;
                remote = {
                  uri = vmUri;
                  identity = vmIdentity;
                };
              };
            };
          };
        in
        {
          inherit (home.warashi.chelly.prepare.package) hostArgs;
          preRun =
            home.warashi.chelly.settings.profiles.default.pre_run == [
              [ (lib.getExe home.warashi.chelly.prepare.package) ]
            ];
        };
      expected = {
        hostArgs = [
          "--oom-score-adj=1000"
          "--log-driver=none"
        ];
        preRun = true;
      };
    };
    test-dedicated-abbreviates-the-web-run = {
      expr = linuxRemoteChellyHome.programs.fish.shellAbbrs.chelly-web;
      expected = "chelly run --profile web --workspace web";
    };
    test-dedicated-leaves-egress-open-by-default = {
      expr = lib.mapAttrs (
        _: profile: profile.run_args
      ) linuxRemoteChellyHome.warashi.chelly.settings.profiles;
      expected = {
        default = [ ];
        handoff = [ "--network=none" ];
        web = [ ];
      };
    };
    # agent の profile はどれも egress の網に入り、起動前に網と proxy を用意する。
    # agent は proxy の名前を引き、入れ子の podman は中継から pull する。
    test-mac-egress-puts-agents-behind-the-proxy-when-enabled = {
      expr =
        let
          home = chellyHomeConfig {
            pkgs = darwinPkgs;
            hostHomeModule = ./test-mac-host.nix;
            extraModules = [ { warashi.chelly.egress.enable = true; } ];
          };
          inherit (home.warashi.chelly)
            settings
            runtime_options
            egress
            ;
        in
        {
          profiles = lib.mapAttrs (_: profile: profile.run_args) settings.profiles;
          preRun = lib.unique (
            lib.mapAttrsToList (_: profile: profile.pre_run or [ ]) (
              removeAttrs settings.profiles [ "handoff" ]
            )
          );
          setup = lib.getExe egress.package;
          containerCmd = settings.container_cmd;
          proxy = lib.filter (lib.hasPrefix "--env=HTTPS_PROXY=") runtime_options.podman.run;
          node = lib.elem "--env=NODE_USE_ENV_PROXY=1" runtime_options.podman.run;
          registries = lib.filter (lib.hasInfix "registries.conf.d") settings.additional_mounts;
        };
      expected = {
        profiles = {
          default = [ "--network=chelly-egress-daily" ];
          handoff = [ "--network=none" ];
          restricted = [ "--network=chelly-egress-restricted" ];
          web = [ "--network=chelly-egress-web" ];
        };
        preRun = [ darwinPreRun ];
        setup = lib.getExe darwinEgressSetup;
        containerCmd = "podman";
        proxy = [ "--env=HTTPS_PROXY=http://chelly-egress-proxy:3128" ];
        node = true;
        registries = [
          "/Users/warashi/.local/share/chelly/egress-registries.conf:/etc/containers/registries.conf.d/50-chelly-egress.conf:ro"
        ];
      };
    };
    # 準備も agent と同じく internal network に置き、外へは proxy だけを通す。
    # network と proxy は pre_run の先に走る egress の setup が用意し、token を持つ中継だけが上流へ出る
    # network にもつながる。
    test-mac-egress-puts-the-preparation-behind-the-proxy-when-both-are-enabled = {
      expr =
        let
          prepared =
            egress:
            (chellyHomeConfig {
              pkgs = darwinPkgs;
              hostHomeModule = ./test-mac-host.nix;
              extraModules = [
                {
                  warashi.chelly.prepare.enable = true;
                  warashi.chelly.egress.enable = lib.mkForce egress;
                }
              ];
            }).warashi.chelly;
          inherit (prepared true) prepare egress;
          installs = text: lib.hasInfix text prepare.package.installPhase;
        in
        {
          network = installs "CHELLY_PREPARE_NETWORK chelly-egress-prepare";
          order =
            (prepared true).settings.profiles.default.pre_run == [
              [ (lib.getExe egress.package) ]
              [ (lib.getExe prepare.package) ]
            ];
          relay = prepare.network.relayNetworks;
          proxy = lib.filter (lib.hasPrefix "--env=HTTPS_PROXY=") prepare.package.runArgs;
          withoutEgress = (prepared false).prepare.network.name;
        };
      expected = {
        network = true;
        order = true;
        relay = [ "chelly-egress" ];
        proxy = [ "--env=HTTPS_PROXY=http://chelly-egress-proxy:3128" ];
        withoutEgress = "chelly-prepare";
      };
    };
    # 準備は proxy の後ろからも chelly-go-proxy に平文 http で届き、private な Go module を取れる。
    # agent の profile には通さない。
    test-mac-egress-lets-the-preparation-reach-go-proxy = {
      expr =
        let
          squid =
            allow:
            lib.splitString "\n"
              (builtins.fromJSON
                (chellyHomeConfig {
                  pkgs = darwinPkgs;
                  hostHomeModule = ./test-mac-host.nix;
                  extraModules = [
                    {
                      warashi.chelly.prepare.enable = true;
                      warashi.chelly.goProxy.allow = allow;
                    }
                  ];
                }).warashi.chelly.egress.package.spec.text
              ).proxy.config;
          goProxyLines = lines: lib.filter (lib.hasInfix "go_proxy") lines;
        in
        {
          withGoProxy = goProxyLines (squid [ "github.com/acme/private" ]);
          withoutGoProxy = goProxyLines (squid [ ]);
        };
      expected = {
        withGoProxy = [
          "acl go_proxy dstdomain -n host.containers.internal"
          "acl go_proxy_port port 3140"
          "http_access allow from_prepare !CONNECT go_proxy go_proxy_port"
        ];
        withoutGoProxy = [ ];
      };
    };
    # 準備の宛先は repo の依存で変わるので名前では絞らず、web と同じく公開の 80・443 だけを通す。
    test-mac-egress-lets-the-preparation-reach-public-web = {
      expr = lib.filter (lib.hasInfix "_prepare") (
        lib.splitString "\n"
          (builtins.fromJSON
            (chellyHomeConfig {
              pkgs = darwinPkgs;
              hostHomeModule = ./test-mac-host.nix;
              extraModules = [ { warashi.chelly.prepare.enable = true; } ];
            }).warashi.chelly.egress.package.spec.text
          ).proxy.config
      );
      expected = [
        "acl from_prepare myportname prepare"
        "http_access deny from_prepare CONNECT !tls"
        "http_access allow from_prepare web_ports !private"
      ];
    };
    # 本人の podman は host のまま使えるよう、専用入口から呼ぶ podman だけを guest に向ける。
    test-linux-remote-wrapper-targets-vm-only = {
      expr =
        let
          text = (findWrapper linuxRemoteChellyHome).script.text;
          exports = lib.filter (lib.hasPrefix "export CONTAINER_") (lib.splitString "\n" text);
        in
        {
          inherit exports;
          exportsFirst = lib.hasPrefix "#!${linuxPkgs.runtimeShell}\nexport CONTAINER_" text;
          ownerPodmanConfig = linuxRemoteChellyHome.services.podman.enable;
          podman = installsPodman linuxRemoteChellyHome;
          macExports = lib.hasInfix "export CONTAINER_" (findWrapper darwinChellyHome).script.text;
        };
      expected = {
        exports = [
          "export CONTAINER_HOST=${lib.escapeShellArg vmUri}"
          "export CONTAINER_SSHKEY=${lib.escapeShellArg vmIdentity}"
        ];
        exportsFirst = true;
        ownerPodmanConfig = false;
        podman = true;
        macExports = false;
      };
    };
    # 網を書き忘れた profile は既定の網で agent を起動してしまうので、評価で止める。
    test-mac-egress-rejects-profiles-without-a-network = {
      expr = evaluates (chellyHomeConfig {
        pkgs = darwinPkgs;
        hostHomeModule = ./test-mac-host.nix;
        extraModules = [ { warashi.chelly.settings.profiles.extra.pre_run = [ [ "true" ] ]; } ];
      });
      expected = false;
    };
    test-mac-egress-accepts-profiles-with-a-network = {
      expr = evaluates (chellyHomeConfig {
        pkgs = darwinPkgs;
        hostHomeModule = ./test-mac-host.nix;
        extraModules = [ { warashi.chelly.settings.profiles.extra.run_args = [ "--network=none" ]; } ];
      });
      expected = true;
    };
    test-linux-chelly-requires-remote-vm = {
      expr = {
        withoutRemote = evaluates (chellyHomeConfig {
          pkgs = linuxPkgs;
          hostHomeModule = {
            warashi.chelly = {
              enable = true;
              uid = 1000;
              gid = 100;
            };
          };
        });
        withRemote = evaluates linuxRemoteChellyHome;
      };
      expected = {
        withoutRemote = false;
        withRemote = true;
      };
    };
    test-mac-dedicated-wrapper-ships-completions = {
      expr =
        let
          wrapper = lib.findFirst (
            package: (package.name or "") == "chelly-wrapper"
          ) null darwinChellyHome.home.packages;
        in
        {
          name = wrapper.completions.name or null;
          joined = lib.elem "${wrapper.completions or ""}" wrapper.paths;
        };
      expected = {
        name = "chelly-completions";
        joined = true;
      };
    };
  };
in
assert lib.assertMsg (tests == [ ]) (builtins.toJSON tests);
runCommand "chelly-config-check"
  {
    nativeBuildInputs = [
      bash
      coreutils
      gawk
      git
      jq
      nix
    ];
  }
  # 作業場所を $out ではなく $TMPDIR に置くのは、実 nix の入れ子 store や cache、
  # 実 nix の store path を埋め込んだラッパーを check の出力に残さないため。
  # 判定に使う出力は失敗時に build log へ出るので、$out には何も写さない。
  ''
    ${bash}/bin/bash ${./entrypoint-test.sh} ${./Dockerfile} "$TMPDIR/entrypoint-test" ${nix}/bin/nix ${stdenv.hostPlatform.system}
    ${lib.optionalString stdenv.hostPlatform.isLinux ''
      mkdir -p "$TMPDIR/chelly-config/chelly"
      cp ${linuxChellyConfig} "$TMPDIR/chelly-config/chelly/config.toml"
      export XDG_CONFIG_HOME="$TMPDIR/chelly-config"
      root=$(${linuxChelly} config get handoff_root)
      [[ $root == /srv/chelly-workspaces ]] || { echo "handoff_root: $root" >&2; exit 1; }
      profiles=$(${linuxChelly} __complete run --profile "" | grep -v '^:' | tr '\n' ' ')
      [[ $profiles == "default handoff restricted web " ]] || { echo "profiles: $profiles" >&2; exit 1; }
    ''}
    mkdir "$out"
  ''
