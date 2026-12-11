{
  lib,
  runCommand,
  jq,
  stdenv,
  linuxPkgs,
  homeManagerLib,
  inputs,
  ...
}:
let
  home =
    (homeManagerLib.homeManagerConfiguration {
      pkgs = linuxPkgs;
      extraSpecialArgs = { inherit inputs; };
      modules = [
        ./default.nix
        {
          home = {
            username = "warashi";
            homeDirectory = "/home/warashi";
            stateVersion = "24.11";
          };
        }
      ];
    }).config;
  initLua = home.xdg.configFile."rex/init.lua".source;
  rex = inputs.rex.packages.${stdenv.hostPlatform.system}.rex;
in
runCommand "rex-config-check"
  {
    nativeBuildInputs = [
      jq
      rex
    ];
  }
  ''
    export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
    mkdir -p "$HOME/.config/rex" "$XDG_RUNTIME_DIR"
    cp ${initLua} "$HOME/.config/rex/init.lua"

    rex config check --json >check.json
    jq -e '.diagnostics == []' check.json >/dev/null

    # keymap は server が読んだ設定を答える。server は最初の rex コマンドが立てる。
    rex keymap --json >keymap.json
    binding() {
      jq -r --arg key "$1" '.bindings[] | select(.keys == [$key]) | .action' keymap.json
    }
    test "$(binding cmd+e)" = pane.view_activity
    test "$(binding cmd+o)" = rn

    run_action() {
      rex do ${./action-harness.lua} init="$HOME/.config/rex/init.lua" action="$1" block="''${2:-}" --json
    }
    run_action rn | jq -e '
      length == 1 and .[0].focus and
      .[0].layout.block.options == {initial_input: " rn; exit\n"}' >/dev/null

    mkdir "$out"
  ''
