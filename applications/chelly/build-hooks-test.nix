{
  lib,
  runCommand,
  util-linux,
  writeShellScript,
}:
let
  wrapBuild = (import ./build-hooks.nix { inherit lib; }).wrap;
  fakeChelly = writeShellScript "fake-chelly" ''
    echo "chelly $*" >>"$OUT"
    if [ -n "''${SLEEP:-}" ]; then
      trap 'echo "chelly interrupted" >>"$OUT"; exit 130' INT
      sleep 5 &
      wait
    fi
    exit "''${FAKE_STATUS:-0}"
  '';
  hooked = writeShellScript "hooked" (
    wrapBuild {
      before = ''echo before >>"$OUT"'';
      after = ''echo after >>"$OUT"'';
    } fakeChelly
  );
  plain = writeShellScript "plain" (
    wrapBuild {
      before = "";
      after = "";
    } fakeChelly
  );
in
runCommand "chelly-build-hooks-test" { } ''
  set -eu
  fail() { echo "FAIL: $*" >&2; cat "$OUT" >&2; exit 1; }
  export OUT=$TMPDIR/out

  : >"$OUT"
  status=0; FAKE_STATUS=3 ${hooked} build --no-cache || status=$?
  [ "$status" = 3 ] || fail "build returned $status"
  [ "$(cat "$OUT")" = "$(printf 'before\nchelly build --no-cache\nafter')" ] || fail "build hooks"

  : >"$OUT"
  ${hooked} run || fail "run failed"
  [ "$(cat "$OUT")" = "chelly run" ] || fail "run hooks"

  : >"$OUT"
  status=0
  SLEEP=1 ${util-linux}/bin/setsid -w bash -c '( sleep 0.5; kill -INT -- -$$ ) & exec ${hooked} build' || status=$?
  [ "$status" = 130 ] || fail "interrupted build returned $status"
  [ "$(cat "$OUT")" = "$(printf 'before\nchelly build\nchelly interrupted\nafter')" ] || fail "interrupted build hooks"

  : >"$OUT"
  status=0; FAKE_STATUS=4 ${plain} build || status=$?
  [ "$status" = 4 ] || fail "plain build returned $status"
  [ "$(cat "$OUT")" = "chelly build" ] || fail "plain build"

  mkdir "$out"
''
