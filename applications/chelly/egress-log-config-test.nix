{
  lib,
  runCommand,
  jq,
  darwinPkgs,
  homeManagerLib,
  chellyModuleInputs,
}:
let
  chellyHomeConfig = import ./test-home.nix {
    inherit homeManagerLib chellyModuleInputs;
  };

  mac = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = ./test-mac-host.nix;
  };
  macWithoutLog = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = ./test-mac-host.nix;
    extraModules = [ { warashi.chelly.egressLog.enable = lib.mkForce false; } ];
  };
  # build の hook は sandbox の中で走らせて、書いた印を読む。
  macWithRelativeLog = chellyHomeConfig {
    pkgs = darwinPkgs;
    hostHomeModule = ./test-mac-host.nix;
    extraModules = [ { warashi.chelly.egressLog.logPath = lib.mkForce "egress.jsonl"; } ];
  };
  hooks = macWithRelativeLog.warashi.chelly.buildHooks;

  logPath = mac.warashi.chelly.egressLog.logPath;
  podmans = config: {
    path = (lib.findFirst (p: (p.pname or "") == "podman") null config.home.packages).drvPath;
    machine = config.services.podman.package.drvPath;
  };
  loggingPodman =
    (darwinPkgs.podman.override {
      gvproxy = darwinPkgs.callPackage ./egress-log/package.nix {
        inherit logPath;
      };
    }).drvPath;

  tests = lib.runTests {
    # PATH の podman と machine を起動する podman が違うと、PATH から起動した machine は
    # 記録の無い gvproxy を使う。
    test-mac-starts-machines-with-logging-gvproxy = {
      expr = podmans mac;
      expected = {
        path = loggingPodman;
        machine = loggingPodman;
      };
    };
    # VM に共有する領域に置くと、agent が記録を書き換えられる。
    test-log-stays-outside-vm-shares = {
      expr = {
        inherit logPath;
        shared = lib.any (
          volume: lib.hasPrefix (lib.head (lib.splitString ":" volume)) logPath
        ) mac.services.podman.machines.chelly.volumes;
      };
      expected = {
        logPath = "/Users/warashi/Library/Logs/chelly-egress.jsonl";
        shared = false;
      };
    };
    test-nothing-changes-without-log = {
      expr = podmans macWithoutLog;
      expected = {
        path = darwinPkgs.podman.drvPath;
        machine = darwinPkgs.podman.drvPath;
      };
    };
  };
in
assert lib.assertMsg (tests == [ ]) (builtins.toJSON tests);
runCommand "chelly-egress-log-config-check" { nativeBuildInputs = [ jq ]; } ''
  set -eu
  # build の期間を、gvproxy の記録と同じファイルの同じ時刻の書式の印で挟む。
  echo '{"time":"2026-11-29T07:00:00Z","proto":"tcp","dst":"203.0.113.1:443"}' >egress.jsonl
  ${hooks.before}
  ${hooks.after}
  events=$(jq -r 'select(.proto == "mark") | .event' egress.jsonl | paste -sd,)
  [ "$events" = build-start,build-end ] || { echo "marks: $events" >&2; exit 1; }
  jq -e -s '[.[] | select(.proto == "mark") | .time | fromdateiso8601] | length == 2' egress.jsonl >/dev/null
  mkdir "$out"
''
