{
  callPackage,
  lib,
  runCommand,
  writeShellScriptBin,
}:
let
  # EXISTING にある volume だけが存在し、BUSY にある volume はコンテナが使っている。
  # 状態を変える呼び出しだけを OUT に残す。
  fakePodman = writeShellScriptBin "podman" ''
    case "$1 $2" in
    "image prune" | "volume rm") echo "podman $*" >>"$OUT" ;;
    "volume exists") [[ " $EXISTING " == *" $3 "* ]] ;;
    "system df") [[ -z ''${DF_FAILS:-} ]] ;;
    "ps --all")
      volume=''${*: -1}
      if [[ " ''${BUSY:-} " == *" ''${volume#volume=} "* ]]; then echo c0ffee; fi
      ;;
    esac
  '';
  reclaim = lib.getExe (
    callPackage ./package.nix {
      podman = fakePodman;
      volumes = [
        "nix"
        "go"
      ];
    }
  );
in
runCommand "chelly-vm-reclaim-test" { } ''
  set -eu
  fail() { echo "FAIL: $*" >&2; cat "$OUT" >&2; exit 1; }
  export OUT=$TMPDIR/out EXISTING BUSY DF_FAILS=
  # 期待する終了コード、期待する呼び出し、mode の順に渡す。
  check() {
    local want_status=$1 want_calls=$2 status=0
    : >"$OUT"
    ${reclaim} "$3" >/dev/null 2>&1 || status=$?
    [ "$status" = "$want_status" ] || fail "$3 returned $status"
    [ "$(cat "$OUT")" = "$want_calls" ] || fail "$3 (EXISTING=$EXISTING BUSY=$BUSY)"
  }

  EXISTING="nix go" BUSY=""
  check 0 "podman image prune --force" images
  check 0 "podman volume rm nix go" volumes
  check 0 "$(printf 'podman image prune --all --force\npodman volume rm nix go')" all
  check 64 "" unknown

  EXISTING="go" BUSY=""
  check 0 "podman volume rm go" volumes

  EXISTING="" BUSY=""
  check 0 "" volumes

  # 1 つでも使われていれば、どの volume も消さずに一時的な失敗で終わる。
  EXISTING="nix go" BUSY="go"
  check 75 "" volumes
  check 75 "podman image prune --all --force" all
  check 0 "podman image prune --force" images

  # disk が満杯で内訳を出せなくても、回収は進める。
  EXISTING="nix go" BUSY="" DF_FAILS=1
  check 0 "$(printf 'podman image prune --all --force\npodman volume rm nix go')" all

  mkdir "$out"
''
