{ pkgs, ... }:
{
  ssh-auth-sock-relink = pkgs.callPackage ./relink-test.nix { };
}
