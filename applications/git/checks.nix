{ pkgs, ... }:
{
  require-signed-push = pkgs.callPackage ./signed-push/package.nix { };
}
