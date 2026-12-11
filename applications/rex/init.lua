-- command で起動しないのは、command には login shell の対話用の設定が効かず、fish の関数の
-- rn が見えないため。先頭の空白で fish の履歴に残さない。
local function float(bounds, input)
  rex.session.new_layer({
    bounds = bounds,
    focus = true,
    layout = rex.layout.block({
      flavor = "com.superlogical.terminal.shell",
      options = { initial_input = " " .. input .. "; exit\n" },
    }),
  })
end

rex.action({
  name = "rn",
  title = "Open Session in Directory",
  run = function()
    float({ 0.15, 0.15, 0.7, 0.7 }, "rn")
  end,
})

rex.action({
  name = "promptpane",
  title = "Write Prompt in Emacs",
  run = function(ctx)
    float({ 0.05, 0.6, 0.9, 0.35 }, "rex-promptpane " .. ctx.block_id)
  end,
})

rex.bind("cmd+e", "pane.view_activity")
rex.bind("cmd+i", "promptpane")
rex.bind("cmd+o", "rn")
