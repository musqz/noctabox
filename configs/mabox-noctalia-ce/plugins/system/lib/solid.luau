--!nonstrict
-- Solid background for panels attached to a transparent bar. The Configs card "Solid panels" turns it on; off follows the bar.
local M = {}

local function on()
  local base = noctalia.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = noctalia.getenv("HOME") .. "/.local/state"
  end
  return noctalia.readFile(base .. "/mabox-noctalia-ce/solid-panels") ~= nil
end

-- Always send both props: a retained node would keep an old fill.
function M.fill()
  return on() and "surface" or "surface/0"
end

function M.radius()
  return on() and 12 or 0
end

return M
