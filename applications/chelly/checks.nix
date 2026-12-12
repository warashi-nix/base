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
  chelly-prepare = pkgs.callPackage ./prepare/package.nix {
    stateDirectory = "/tmp/chelly-prepare";
    workspaces = "/srv/chelly-workspaces";
    next = "/bin/false";
  };
}
