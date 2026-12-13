--!nonstrict
local open, _, tick = require("./lib/configs.luau")("right")
open()
function update()
  tick()
end
