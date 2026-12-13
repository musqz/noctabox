--!nonstrict
local open, _, tick = require("./lib/configs.luau")("left")
open()
function update()
  tick()
end
