# registry は CONNECT では pull と push を見分けられないので、agent には許さず、上流ごとの
# pull-through の中継から pull させる。
{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.warashi.chelly;
  ecfg = cfg.egress;
  external = "chelly-egress";
  proxyName = "chelly-egress-proxy";
  proxyUrl = "http://${proxyName}:3128";
  # podman が自動で割り当てる 10.89.0.0/24 から順の subnet と重ならないよう、上の方を使う。
  profiles = {
    daily = {
      subnet = 200;
      allow = ecfg.allow.daily;
      mirrors = true;
      agent = true;
      goProxy = true;
    };
    restricted = {
      subnet = 201;
      allow = ecfg.allow.restricted;
      mirrors = false;
      agent = true;
      goProxy = false;
    };
    web = {
      subnet = 202;
      allow = null;
      mirrors = true;
      agent = true;
      goProxy = true;
    };
    # 宛先は repo の依存で変わるので、web と同じく名前では絞らない。
    prepare = {
      subnet = 203;
      allow = null;
      mirrors = false;
      agent = false;
      goProxy = cfg.prepare.enable;
    };
  };
  address = profile: "10.89.${toString profile.subnet}.2";
  mirrors = {
    chelly-egress-docker = {
      registry = "docker.io";
      upstream = "https://registry-1.docker.io";
    };
    chelly-egress-quay = {
      registry = "quay.io";
      upstream = "https://quay.io";
    };
    chelly-egress-ghcr = {
      registry = "ghcr.io";
      upstream = "https://ghcr.io";
    };
  };

  squidConfig = concatStringsSep "\n" (
    [
      "pid_filename /tmp/squid.pid"
      "access_log stdio:/dev/stdout"
      "cache_log stdio:/dev/stderr"
      "cache deny all"
      "acl CONNECT method CONNECT"
      "acl tls port 443"
      "acl web_ports port 80 443"
      "acl private dst 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 ::1 fc00::/7 fe80::/10"
    ]
    ++ concatLists (
      mapAttrsToList (name: profile: [
        "http_port ${address profile}:3128 name=${name}"
        "acl from_${name} myportname ${name}"
      ]) profiles
    )
    # 許可リストの行は dst を見ず、dstdomain -n で名前を引かずに決める。各行は左から評価され、
    # 着信の profile が違えばそこで止まるので、後ろの web の dst は他の profile の名前を引かない。
    ++ concatLists (
      mapAttrsToList (
        name: profile:
        optionals (profile.allow != null && profile.allow != [ ]) [
          "acl allow_${name} dstdomain -n ${concatStringsSep " " profile.allow}"
          "http_access allow from_${name} CONNECT tls allow_${name}"
        ]
      ) profiles
    )
    # web の行は private な宛先と 80・443 以外を許さないので、go-proxy はその前に許す。
    ++ optionals (cfg.goProxy.allow != [ ]) (
      [
        "acl go_proxy dstdomain -n ${cfg.goProxy.host}"
        "acl go_proxy_port port ${toString cfg.goProxy.port}"
      ]
      ++ concatLists (
        mapAttrsToList (
          name: profile:
          optionals profile.goProxy [ "http_access allow from_${name} !CONNECT go_proxy go_proxy_port" ]
        ) profiles
      )
    )
    ++ concatLists (
      mapAttrsToList (
        name: profile:
        optionals (profile.allow == null) [
          "http_access deny from_${name} CONNECT !tls"
          "http_access allow from_${name} web_ports !private"
        ]
      ) profiles
    )
    ++ [
      "http_access deny all"
      ""
    ]
  );

  spec = pkgs.writeText "chelly-egress.json" (
    builtins.toJSON {
      inherit external;
      profiles = mapAttrs (name: profile: {
        network = "chelly-egress-${name}";
        subnet = "10.89.${toString profile.subnet}.0/24";
        proxy = address profile;
        inherit (profile) mirrors agent;
      }) profiles;
      proxy = {
        name = proxyName;
        image = "docker.io/ubuntu/squid:latest@sha256:6a097f68bae708cedbabd6188d68c7e2e7a38cedd05a176e1cc0ba29e3bbe029";
        config = squidConfig;
      };
      mirror = {
        image = "docker.io/library/registry:3@sha256:29172d09b5bc18e830ee72cb587f969766f6305b479daacab52575e1bbc27469";
        volume = "chelly-egress-mirror";
        upstreams = mapAttrs (_: mirror: mirror.upstream) mirrors;
      };
    }
  );

  registriesConfig = pkgs.writeText "chelly-egress-registries.conf" (
    concatStrings (
      mapAttrsToList (name: mirror: ''
        [[registry]]
        prefix = "${mirror.registry}"
        location = "${mirror.registry}"
        [[registry.mirror]]
        location = "${name}:5000"
        insecure = true

      '') mirrors
    )
  );
  # VM に共有する領域に実体を置く。Mac の /nix は VM に無い。
  registriesPath = "${config.xdg.dataHome}/chelly/egress-registries.conf";
  localNames = [
    "localhost"
    "127.0.0.1"
    "::1"
  ];
  noProxy = concatStringsSep "," (localNames ++ attrNames mirrors);
  proxyEnv = noProxy: [
    "--env=HTTPS_PROXY=${proxyUrl}"
    "--env=https_proxy=${proxyUrl}"
    "--env=HTTP_PROXY=${proxyUrl}"
    "--env=http_proxy=${proxyUrl}"
    "--env=NO_PROXY=${noProxy}"
    "--env=no_proxy=${noProxy}"
    # Node の fetch と https は、これが無いと proxy の環境変数を見ない。
    "--env=NODE_USE_ENV_PROXY=1"
  ];

  package = pkgs.callPackage ./package.nix {
    podman = cfg.podmanPackage;
    inherit spec;
  };
  setup = getExe package;
  agentNetwork = name: [ "--network=chelly-egress-${name}" ];
  # agent が既定の網で起動しないよう、どの profile も egress の網を持つことを確かめる。
  profilesWithoutNetwork = attrNames (
    filterAttrs (
      _: profile: !(any (hasPrefix "--network=") (profile.run_args or [ ]))
    ) cfg.settings.profiles
  );
in
{
  options.warashi.chelly.egress = {
    enable = mkEnableOption "agent の外向きの通信を profile ごとの許可リストに絞る";
    allow = {
      restricted = mkOption {
        type = types.listOf types.str;
        default = [
          "api.anthropic.com"
          "claude.ai"
          "platform.claude.com"
        ];
        description = "`chelly run --profile restricted` の agent が CONNECT できる名前 (443 だけ)。";
      };
      daily = mkOption {
        type = types.listOf types.str;
        default = ecfg.allow.restricted ++ [
          "api.github.com"
          "github.com"
        ];
        defaultText = literalExpression ''config.warashi.chelly.egress.allow.restricted ++ [ "api.github.com" "github.com" ]'';
        description = "profile を選ばない agent が CONNECT できる名前 (443 だけ)。";
      };
    };
    package = mkOption {
      type = types.package;
      readOnly = true;
      internal = true;
      description = "The chelly-egress-setup built from this configuration.";
    };
  };

  config = mkIf (cfg.enable && ecfg.enable) {
    assertions = [
      {
        assertion = all (name: profiles ? ${name} && profiles.${name}.agent) (
          attrNames (removeAttrs cfg.agentProfiles [ "default" ])
        );
        message = "warashi.chelly.egress has no network for some of warashi.chelly.agentProfiles";
      }
      {
        assertion = profilesWithoutNetwork == [ ];
        message = "chelly profiles without an egress network: ${concatStringsSep ", " profilesWithoutNetwork}";
      }
    ];

    warashi.chelly = {
      egress.package = package;
      agentProfiles = {
        default = agentNetwork "daily";
        restricted = agentNetwork "restricted";
        web = agentNetwork "web";
      };
      # network と proxy を起こしてから、他の準備を走らせる。
      agentPreRun = mkBefore [ [ setup ] ];
      settings.additional_mounts = [
        "${registriesPath}:/etc/containers/registries.conf.d/50-chelly-egress.conf:ro"
      ];
      runtime_options.podman.run = proxyEnv noProxy;
      prepare.network = mkIf cfg.prepare.enable {
        name = "chelly-egress-prepare";
        relayNetworks = [ external ];
        runArgs = proxyEnv (concatStringsSep "," localNames);
      };
    };

    home.activation.chelly-egress-registries = hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${pkgs.coreutils}/bin/install -D -m 0444 ${registriesConfig} ${escapeShellArg registriesPath}
    '';
  };
}
