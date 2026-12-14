{
  coreutils,
  jq,
  writeShellApplication,
}:
# emacsclient と rex は呼び出し元の login shell の PATH から取る。Mac の rex は Rex.app が持つ。
writeShellApplication {
  name = "rex-promptpane";
  runtimeInputs = [
    coreutils
    jq
  ];
  text = ''
    block="$1"
    # 拡張子で warashi-quick-input-mode にし、C-c C-c で送り C-c C-k で捨てる。
    file=$(mktemp --suffix=.quick-input)
    trap 'rm -f "$file"' EXIT
    # 送り先から開き直すと、既にある入力欄として比率を直す。開いた action の中で直すと、手元の
    # server では Rex.app の Autobalance Splits より先に届き、均等にされてしまう。
    rex "do" -b "$block" promptpane
    # 送った後も入力欄を残す。C-c C-k はファイルを消すので、それで抜ける。
    while :; do
      emacsclient -t "$file"
      if [ ! -e "$file" ]; then
        break
      fi
      if [ ! -s "$file" ]; then
        continue
      fi
      # rex send は打鍵として書くので、改行で途中送信される。貼り付けの event なら
      # 相手が bracketed paste を有効にしていればそれで包まれる。
      jq -n --rawfile text "$file" '{$text}' |
        rex "do" -b "$block" --args - -e '
          local ok, err = rex.call("block.event", {
            session_id = rex.session_id,
            block_id = rex.block_id,
            event = { type = "paste", payload = { text = rex.args.text } },
          })
          if not ok then error(err) end
        '
      rex send-key -b "$block" enter
      : >"$file"
    done
  '';
}
