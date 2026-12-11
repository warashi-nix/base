-- command で起動しないのは、command には login shell の対話用の設定が効かず、fish の関数の
-- rn が見えないため。先頭の空白で fish の履歴に残さない。
-- Rex は shell が 0 以外で終わると block を残す。
local function shell(input)
  return rex.layout.block({
    flavor = "com.superlogical.terminal.shell",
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

-- floating にしないのは、書いている間も送り先の block を見えるままにするため。
rex.action({
  name = "promptpane",
  title = "Write Prompt in Emacs",
  run = function(ctx)
    rex.session.new_split({
      anchor_id = ctx.block_id,
      direction = "vertical",
      side = "after",
      focus = true,
      layout = shell("rex-promptpane " .. ctx.block_id .. "; exit"),
    })
  end,
})

-- rex forward ssh-agent は session ごとに前面で動き続ける。rex.exec.start で裏に回さず手元の server の
-- 1 session に window として束ねるのは、その session を閉じれば全部止められるようにするため。
-- --agent を渡さないのは、block の SSH_AUTH_SOCK を Rex が手元の server の SSH_AUTH_SOCK へ繋ぐため。
-- GUI から起動した server の PATH に rex があるとは限らないので、Rex が block に渡す REX_BIN_DIR を使う。
rex.action({
  name = "forward_ssh_agent",
  title = "Forward SSH Agent to This Session",
  run = function(ctx)
    if not ctx.server then
      return
    end
    local label = "ssh-agent"
    local window = {
      window_label = ctx.server .. " " .. ctx.session_id,
      layout = rex.layout.block({
        flavor = "com.superlogical.terminal.shell",
        options = {
          shell = "none",
          command = {
            "/bin/sh",
            "-c",
            'exec "$REX_BIN_DIR/rex" -S "$1" forward ssh-agent -s "$2"',
            "sh",
            ctx.server,
            ctx.session_id,
          },
        },
      }),
    }
    for _, session in ipairs(rex.call("session.list").sessions) do
      if session.label == label then
        -- 別の session に block を作るには、その session に attach している必要がある。
        rex.call("session.attach", { session_id = session.session_id })
        window.session_id = session.session_id
        window.focus = false
        rex.call("session.new_window", window)
        return
      end
    end
    rex.call("session.create", { label = label, initial_windows = { window } })
  end,
})

rex.bind("cmd+e", "pane.view_activity")
rex.bind("cmd+i", "promptpane")
rex.bind("cmd+o", "rn")
rex.bind("cmd+shift+a", "forward_ssh_agent")
