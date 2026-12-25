{
  callPackage,
  python3,
  runCommand,
}:
let
  extract = "${callPackage ./package.nix { }}/bin/chelly-vm-extract-vbios";
in
runCommand "chelly-vm-extract-vbios-test" { nativeBuildInputs = [ python3 ]; } ''
  set -eu
  fail() { echo "FAIL: $*" >&2; exit 1; }
  # 別の GPU の image の後に対象の image を置いた VFCT を作る。2 つ目の引数は対象の image の中身。
  vfct() {
    python3 - "$1" "$2" <<'EOF'
  import struct, sys
  def image(vendor, device, content):
      return struct.pack("<IIIHHHHII", 0, 0, 0, vendor, device, 0, 0, 0, len(content)) + content
  header = bytearray(0x4C)
  struct.pack_into("<I", header, 0x34, len(header))
  target = bytes.fromhex(sys.argv[2])
  body = image(0x1002, 0x1234, b"\x55\xaaxx") + image(0x1002, 0x15BF, target)
  open(sys.argv[1], "wb").write(bytes(header) + body)
  EOF
  }
  mkdir dev
  echo 0x1002 >dev/vendor
  echo 0x15bf >dev/device

  vfct VFCT 55aa0102
  ${extract} VFCT dev out || fail "matching image was not extracted"
  [ "$(od -An -tx1 out | tr -d ' \n')" = 55aa0102 ] || fail "extracted the wrong image"

  vfct VFCT 00000102
  ! ${extract} VFCT dev out2 || fail "accepted an image without the option ROM signature"

  echo 0x1681 >dev/device
  ! ${extract} VFCT dev out3 || fail "accepted a VFCT without the device"
  touch $out
''
