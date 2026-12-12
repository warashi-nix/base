{ pkgs, ... }:
{
  brainium-handoff-pending = pkgs.callPackage ./package.nix { };
}
