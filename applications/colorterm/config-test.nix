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
  mac = home darwinPkgs;
  linux = home linuxPkgs;

  tests = lib.runTests {
    test-sets-truecolor-for-the-whole-login-session-on-macos = {
      expr = {
        inherit (mac.launchd.agents.colorterm) enable;
        inherit (mac.launchd.agents.colorterm.config) ProgramArguments RunAtLoad;
      };
      expected = {
        enable = true;
        ProgramArguments = [
          "/bin/launchctl"
          "setenv"
          "COLORTERM"
          "truecolor"
        ];
        RunAtLoad = true;
      };
    };
    test-leaves-linux-untouched = {
      expr = linux.launchd.agents ? colorterm;
      expected = false;
    };
  };
in
assert lib.assertMsg (tests == [ ]) (builtins.toJSON tests);
runCommand "colorterm-config-check" { } ''
  mkdir "$out"
''
