{ pkgs, homeTestArgs }:
let
  chellyTestArgs = removeAttrs homeTestArgs [ "inputs" ] // {
    chellyModuleInputs = homeTestArgs.inputs;
  };
in
{
  chelly-config = pkgs.callPackage ./config-test.nix chellyTestArgs;
  chelly-go-proxy-config = pkgs.callPackage ./go-proxy-config-test.nix chellyTestArgs;
  chelly-egress-log-config = pkgs.callPackage ./egress-log-config-test.nix (
    removeAttrs chellyTestArgs [ "linuxPkgs" ]
  );
  chelly-session-messaging = pkgs.callPackage ./session-messaging-test.nix { };
  chelly-build-hooks = pkgs.callPackage ./build-hooks-test.nix { };
  chelly-go-proxy = pkgs.callPackage ./go-proxy/package.nix { };
  chelly-egress = pkgs.callPackage ./egress/package.nix {
    spec = "/dev/null";
  };
  chelly-gvproxy-egress-log = pkgs.callPackage ./egress-log/package.nix {
    logPath = "/tmp/chelly-egress.log";
  };
  chelly-handoff-session = pkgs.callPackage ./handoff-session/package.nix {
    next = "/bin/false";
    workspaces = "/srv/chelly-workspaces";
    sessionDirectory = "/srv/chelly-workspaces/github.com/example/repo/repo";
  };
  chelly-prepare = pkgs.callPackage ./prepare/package.nix {
    stateDirectory = "/tmp/chelly-prepare";
    workspaces = "/srv/chelly-workspaces";
    next = "/bin/false";
  };
  chelly-profile = pkgs.callPackage ./profile/package.nix {
    profiles.web = [
      "/tmp/managed-settings.json:/etc/claude-code/managed-settings.json:ro"
    ];
    next = "/bin/false";
  };
}
