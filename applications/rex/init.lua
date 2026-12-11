-- command で起動しないのは、Rex が command を login shell を通さず最小の PATH で exec し、
-- nix の profile のコマンドも fish の関数も見えないため。先頭の空白で fish の履歴に残さない。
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

rex.bind("cmd+e", "pane.view_activity")
rex.bind("cmd+o", "rn")
