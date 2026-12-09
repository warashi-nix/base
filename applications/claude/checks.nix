{ pkgs, ... }:
{
  claude-extra-settings = pkgs.callPackage ./extra-settings-test.nix { };
}
