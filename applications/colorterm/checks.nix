{ pkgs, homeTestArgs }:
{
  colorterm-config = pkgs.callPackage ./config-test.nix homeTestArgs;
}
