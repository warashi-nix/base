{ pkgs, homeTestArgs }:
{
  brainium-handoff-config = pkgs.callPackage ./config-test.nix homeTestArgs;
  brainium-handoff-pending = pkgs.callPackage ./package.nix { };
}
