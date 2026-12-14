--!nonstrict
-- On a low screen Noctalia cuts a content-height panel off without scrolling, so put the body in a scroll view.

local height = nil

-- Read once per open: focus can move to another monitor while the panel is shown.
local function screenHeight()
  local name = noctalia.focusedOutputName()
  for _, o in ipairs(noctalia.outputs()) do
    if o.name == name then
      return o.height
    end
  end
  return nil
end

local M = {}
local scale = 1.0

function M.open(uiScale)
  height = screenHeight()
  scale = uiScale
end

-- full: height of the whole panel; chrome: what stays above the body (title row, padding).
function M.wrap(full, chrome, body, revealKey)
  -- 100: bar and screen gaps
  local room = height and math.floor((height - 100) / scale)
  if not room or room >= full then
    return body
  end
  return ui.column({ key = "fit", height = room - chrome }, { ui.scroll({ key = "fitscroll", flexGrow = 1, revealKey = revealKey }, { body }) })
end

return M
