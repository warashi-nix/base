{
  lib,
  runCommand,
  darwinPkgs,
  linuxPkgs,
  homeManagerLib,
  inputs,
}:
let
  home =
    pkgs:
    (homeManagerLib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = { inherit inputs; };
      modules = [
        ./default.nix
        {
          home = {
            username = "warashi";
            homeDirectory = if pkgs.stdenv.hostPlatform.isDarwin then "/Users/warashi" else "/home/warashi";
            stateVersion = "24.11";
          };
        }
      ];
    }).config;
  touchesSshAuthSock = config: lib.hasInfix "SSH_AUTH_SOCK" config.programs.fish.interactiveShellInit;

  tests = lib.runTests {
    test-keeps-ssh-auth-sock-given-by-terminal-or-sshd = {
      expr = {
        mac = touchesSshAuthSock (home darwinPkgs);
        linux = touchesSshAuthSock (home linuxPkgs);
      };
      expected = {
        mac = false;
        linux = false;
      };
    };
  };
in
assert lib.assertMsg (tests == [ ]) (builtins.toJSON tests);
runCommand "fish-config-check" { } ''
  mkdir "$out"
''
