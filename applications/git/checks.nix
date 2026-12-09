{ pkgs, ... }:
{
  git-check-new-ignored = pkgs.callPackage ./handoff/package.nix { };
  require-signed-push = pkgs.callPackage ./signed-push/package.nix { };
}
