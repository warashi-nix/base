{ pkgs, homeTestArgs }:
{
  fish-config = pkgs.callPackage ./config-test.nix homeTestArgs;
}
