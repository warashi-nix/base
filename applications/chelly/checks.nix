{ pkgs, ... }:
{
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
    workspaces = "/srv/chelly-workspaces";
  };
}
