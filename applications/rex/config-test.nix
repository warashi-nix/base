{
  lib,
  callPackage,
  runCommand,
  coreutils,
  writeShellScript,
  writeShellScriptBin,
  jq,
  stdenv,
  darwinPkgs,
  linuxPkgs,
  homeManagerLib,
  inputs,
  ...
}:
let
  homeFor =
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
  home = homeFor linuxPkgs;
  mac = homeFor darwinPkgs;

  tests = lib.runTests {
    test-writes-init-lua-through-rex-module = {
      expr = home.programs.rex.config;
      expected = ./init.lua;
    };
    # Mac の rex は Rex.app が持つ。
    test-leaves-rex-to-the-app-on-macos = {
      expr = {
        inherit (mac.programs.rex) enable package config;
      };
      expected = {
        enable = true;
        package = null;
        config = ./init.lua;
      };
    };
    test-installs-rex-on-linux = {
      expr = lib.getName home.programs.rex.package;
      expected = "rex";
    };
    test-installs-promptpane = {
      expr = lib.any (package: lib.getName package == "rex-promptpane") home.home.packages;
      expected = true;
    };
    # ~/.ssh/config は home-manager で管理していない。
    test-leaves-ssh-config-alone = {
      expr = map (home: home.programs.rex.sshGuard) [
        home
        mac
      ];
      expected = [
        false
        false
      ];
    };
  };
  initLua = home.xdg.configFile."rex/init.lua".source;
  rex = inputs.rex.packages.${stdenv.hostPlatform.system}.rex;
  # home の package は consumer-linux の x86_64-linux 向けなので、他の system の runner では実行できない。
  promptpane = callPackage ./promptpane.nix { };
  # 送られた bytes をそのまま残す。Claude Code と同じく bracketed paste を有効にする。
  reader = writeShellScript "reader" ''
    ${coreutils}/bin/stty raw -echo
    printf '\033[?2004h'
    ${coreutils}/bin/touch "$1.ready"
    exec ${coreutils}/bin/cat >"$1"
  '';
  editor =
    text:
    writeShellScriptBin "emacsclient" ''
      test "$1" = -t
      case "$2" in *.quick-input) ;; *) exit 1 ;; esac
      printf %s ${lib.escapeShellArg text} >"$2"
    '';
in
assert lib.assertMsg (tests == [ ]) (builtins.toJSON tests);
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
    test "$(binding cmd+i)" = promptpane
    test "$(binding shift+cmd+a)" = forward_ssh_agent

    run_action() {
      rex do ${./action-harness.lua} init="$HOME/.config/rex/init.lua" action="$1" block="''${2:-}" --json
    }
    run_action rn | jq -e '
      length == 1 and .[0].method == "new_layer" and .[0].args.focus and
      .[0].args.layout.block.options == {initial_input: " rn; exit 0\n"}' >/dev/null
    # floating だと直前に見ていた block が隠れるので、元の block の下を割く。比率は Rex.app の
    # autobalance に任せる。
    run_action promptpane block:origin | jq -e '
      length == 1 and .[0].method == "new_split" and
      (.[0].args | .anchor_id == "block:origin" and .direction == "vertical" and
        .side == "after" and (has("ratio") | not) and .focus) and
      .[0].args.layout.block.options == {initial_input: " rex-promptpane block:origin; exit\n"}' >/dev/null

    # local の session には手元の agent がもう届くので、何もしない。
    run_action forward_ssh_agent | jq -e 'length == 0' >/dev/null
    # 転送は Mac の local server の ssh-agent session に束ね、session が無ければ作る。
    forward() {
      rex do ${./action-harness.lua} --json --args "$(jq -nc --arg init "$HOME/.config/rex/init.lua" \
        --argjson results "$1" \
        '{init: $init, action: "forward_ssh_agent", server: "hestia-rex", session: "session:remote", exec_results: $results}')"
    }
    forwarder='["--shell=none", "--", "/bin/sh", "-c",
      "\"$REX_BIN_DIR/rex\" -S \"$1\" forward ssh-agent -s \"$2\" || { echo \"exit $?\"; read _; }",
      "sh", "hestia-rex", "session:remote"]'
    run='["/opt/homebrew/bin/rex", "run", "-s", "ssh-agent", "--focus=false", "--label", "hestia-rex session:remote"]'
    new='["/opt/homebrew/bin/rex", "new", "ssh-agent", "--window", "hestia-rex session:remote"]'
    forward '[]' | jq -e --argjson f "$forwarder" --argjson run "$run" '
      . == [{method: "exec", args: ($run + $f)}]' >/dev/null
    forward '[{"ok": false, "code": 1, "stdout": "", "stderr": "Error: session target \"ssh-agent\" not found\n"}]' |
      jq -e --argjson f "$forwarder" --argjson run "$run" --argjson new "$new" '
        . == [{method: "exec", args: ($run + $f)}, {method: "exec", args: ($new + $f)}]' >/dev/null
    # session が無い以外の失敗で作り直すと、ssh-agent session が重複する。
    forward '[{"ok": false, "code": 1, "stdout": "", "stderr": "Error: connection refused\n"}]' |
      jq -e 'length == 1' >/dev/null

    # 空のまま閉じたら何も送らず、書いたら貼り付けてから Enter を送る。
    received="$TMPDIR/received"
    session=$(rex new origin --shell=none -- ${reader} "$received")
    block=$(rex do -s "$session" -e 'return rex.session.list_blocks{}' --json | jq -r '.blocks[0].block_id')
    for _ in $(seq 50); do test -e "$received.ready" && break; sleep 0.1; done
    PATH="${editor ""}/bin:$PATH" ${lib.getExe promptpane} "$block"
    PATH="${editor "line one\nline \"two\""}/bin:$PATH" ${lib.getExe promptpane} "$block"
    expected=$(printf '\033[200~line one\nline "two"\033[201~\r')
    for _ in $(seq 50); do test "$(cat "$received")" = "$expected" && break; sleep 0.1; done
    test "$(cat "$received")" = "$expected"

    mkdir "$out"
  ''
