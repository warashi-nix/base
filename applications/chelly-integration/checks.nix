{ pkgs, ... }:
{
  chelly-integration-config = pkgs.callPackage ./config-test.nix { };
}
