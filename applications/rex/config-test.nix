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

    mkdir "$out"
  ''
