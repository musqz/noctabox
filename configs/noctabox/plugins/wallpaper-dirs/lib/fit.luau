--!nonstrict
-- On a low screen Noctalia cuts a content-height panel off without scrolling, so put the body in a scroll view.

local function uiScale()
  local base = noctalia.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = (noctalia.getenv("HOME") or "") .. "/.local/state"
  end
  local inside, v = false, nil
  for line in string.gmatch(noctalia.readFile(base .. "/noctalia/settings.toml") or "", "[^\n]+") do
    local h = string.match(line, "^%s*%[([^%]]+)%]%s*$")
    if h then
      inside = h == "accessibility"
    elseif inside then
      v = tonumber(string.match(line, "^%s*ui_scale%s*=%s*([%d%.]+)")) or v
    end
  end
  return math.max(0.5, math.min(2.0, v or 1.0))
end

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

function M.open()
  height = screenHeight()
end

-- full: height of the whole panel; chrome: what stays above the body (title row, padding).
function M.wrap(full, chrome, body, revealKey)
  -- 100: bar and screen gaps
  local room = height and math.floor((height - 100) / uiScale())
  if not room or room >= full then
    return body
  end
  return ui.column({ key = "fit", height = room - chrome }, { ui.scroll({ key = "fitscroll", flexGrow = 1, revealKey = revealKey }, { body }) })
end

return M
