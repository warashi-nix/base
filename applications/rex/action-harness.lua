-- init.lua の action を、key や client を介さずに fake の ctx で走らせ、呼んだ session の method と引数を返す。
-- sandbox には login shell が無く、本物の block は作れない。
local actions = {}
rex.action = function(def)
  actions[def.name] = def
end
rex.bind = function() end
local calls = {}
local function record(method)
  return function(args)
    calls[#calls + 1] = { method = method, args = args }
    return {}
  end
end
rex.session = { new_layer = record("new_layer"), new_split = record("new_split") }
dofile(rex.args.init)
actions[rex.args.action].run({ block_id = rex.args.block }, {})
return calls
