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
      ratio = 0.9,
      focus = true,
      layout = shell("rex-promptpane " .. ctx.block_id .. "; exit"),
    })
  end,
})

rex.bind("cmd+e", "pane.view_activity")
rex.bind("cmd+i", "promptpane")
rex.bind("cmd+o", "rn")
