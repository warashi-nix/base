-- init.lua の action を、key や client を介さずに fake の ctx で走らせ、呼んだ session の method と引数を返す。
-- sandbox には login shell が無く、本物の block は作れない。リモートの session も用意できない。
-- rex.call の session.list は args.sessions を返す。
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
rex.call = function(method, args)
  calls[#calls + 1] = { method = method, args = args }
  if method == "session.list" then
    return { sessions = rex.args.sessions or {} }
  end
  return {}
end
local function given(name)
  local value = rex.args[name]
  if value == "" then
    return nil
  end
  return value
end
dofile(rex.args.init)
actions[rex.args.action].run({ block_id = given("block"), session_id = given("session"), server = given("server") }, {})
return calls
