--!nonstrict
local open, handleKey, tick = require("./lib/configs.luau")(false)
function onOpen()
  open()
  panel.setWantsSecondTicks(true)
end
function update()
  tick()
end
function onKey(chord, pressed)
  if pressed then
    handleKey(chord)
  end
end
