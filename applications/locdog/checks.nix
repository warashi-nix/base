{ pkgs, homeTestArgs }:
{
  locdog-config = pkgs.callPackage ./config-test.nix homeTestArgs;
}
