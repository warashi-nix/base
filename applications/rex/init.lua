-- command で起動しないのは、command には login shell の対話用の設定が効かず、fish の関数の
-- rn が見えないため。先頭の空白で fish の履歴に残さない。
-- Rex は shell が 0 以外で終わると block を残す。
local function shell(input, label)
  return rex.layout.block({
    flavor = "com.superlogical.terminal.shell",
    label = label,
    options = { initial_input = " " .. input .. "\n" },
  })
end

rex.action({
  name = "rn",
  title = "Open Session in Directory",
  run = function()
    rex.session.new_layer({
      bounds = { 0.15, 0.15, 0.7, 0.7 },
      focus = true,
      -- 選ばずに抜けると rn は 1 を返すが、それでも閉じる。
      layout = shell("rn; exit 0"),
    })
  end,
})

local function call(method, args)
  local result, err = rex.call(method, args)
  if not result then
    error(err)
  end
  return result
end

-- floating にしないのは、書いている間も送り先の block を見えるままにするため。
-- 入力欄は送った後も残るので、送り先ごとに 1 つに保つ。送り先は label で覚える。
-- 比率を new_split ではなく resize_pane で渡すのは、Rex.app の Autobalance Splits が new_split の
-- 比率を開いた直後に均等にするため。開いた直後の resize は均等化に先を越されないよう、入力欄の
-- 中で shell が起動してから rex-promptpane がこの action を呼び直して行う。既存の入力欄へ移るときも
-- 直すのは、後から均等にされても cmd+i で戻せるようにするため。
local promptpane_label = "promptpane "

local function shrink_promptpane(ctx, promptpane)
  call("session.resize_pane", {
    session_id = ctx.session_id,
    direction = "vertical",
    before_block_id = ctx.block_id,
    after_block_id = promptpane,
    ratio = 0.8,
  })
end

rex.action({
  name = "promptpane",
  title = "Write Prompt in Emacs",
  run = function(ctx)
    local label = promptpane_label .. ctx.block_id
    for _, block in ipairs(call("session.list_blocks", { session_id = ctx.session_id }).blocks or {}) do
      if block.block_id == ctx.block_id and block.label:sub(1, #promptpane_label) == promptpane_label then
        return
      end
      if block.label == label and block.placement == "placed" then
        shrink_promptpane(ctx, block.block_id)
        call("session.focus_block", { session_id = ctx.session_id, block_id = block.block_id })
        return
      end
    end
    rex.session.new_split({
      anchor_id = ctx.block_id,
      direction = "vertical",
      side = "after",
      focus = true,
      layout = shell("rex-promptpane " .. ctx.block_id .. "; exit", label),
    })
  end,
})

-- rex forward ssh-agent は session ごとに前面で動き続ける。rex.exec.start で裏に回さず Mac の local
-- server の 1 session に束ねるのは、その session で止められるようにするため。
-- Rex for Mac でリモートの session を見ていると、rex.call はその session の server へ行くので、Mac で
-- 動くと決まっている rex.exec から Mac の rex CLI で block を作る。GUI から起動した server の PATH に
-- rex があるとは限らないので、hosts の homebrew が入れる絶対パスで呼ぶ。block の中では Rex が渡す
-- REX_BIN_DIR を使う。
-- --agent を渡さないのは、block の SSH_AUTH_SOCK を Rex が local server の SSH_AUTH_SOCK へ繋ぐため。
-- 失敗した block は閉じるとエラーが見えないので、Enter を待ってから閉じる。
rex.action({
  name = "forward_ssh_agent",
  title = "Forward SSH Agent to This Session",
  run = function(ctx)
    if not ctx.server then
      return
    end
    local cli = "/opt/homebrew/bin/rex"
    local session = "ssh-agent"
    local label = ctx.server .. " " .. ctx.session_id
    local forward = {
      "--shell=none",
      "--",
      "/bin/sh",
      "-c",
      '"$REX_BIN_DIR/rex" -S "$1" forward ssh-agent -s "$2" || { echo "exit $?"; read _; }',
      "sh",
      ctx.server,
      ctx.session_id,
    }
    local function argv(head)
      for _, arg in ipairs(forward) do
        head[#head + 1] = arg
      end
      return head
    end
    local run = rex.exec(argv({ cli, "run", "-s", session, "--focus=false", "--label", label }))
    if not run.ok and run.stderr:find("not found", 1, true) then
      rex.exec(argv({ cli, "new", session, "--window", label }))
    end
  end,
})

rex.bind("cmd+e", "pane.view_activity")
rex.bind("cmd+i", "promptpane")
rex.bind("cmd+o", "rn")
rex.bind("cmd+shift+a", "forward_ssh_agent")
