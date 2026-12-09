{ pkgs, ... }:
{
  slack-notify = pkgs.callPackage ./package.nix { };
}
