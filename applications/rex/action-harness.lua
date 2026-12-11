-- init.lua の action を、key や client を介さずに fake の ctx で走らせ、作ろうとした floating layer を返す。
-- sandbox には login shell が無く、本物の layer は作れない。
local actions = {}
rex.action = function(def)
  actions[def.name] = def
end
rex.bind = function() end
local layers = {}
rex.session = {
  new_layer = function(args)
    layers[#layers + 1] = args
    return {}
  end,
}
dofile(rex.args.init)
actions[rex.args.action].run({ block_id = rex.args.block }, {})
return layers
