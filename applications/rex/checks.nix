{ pkgs, homeTestArgs }:
{
  rex-config = pkgs.callPackage ./config-test.nix homeTestArgs;
}
