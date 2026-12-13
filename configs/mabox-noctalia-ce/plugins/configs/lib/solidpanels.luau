--!nonstrict
-- Solid panels on a transparent bar: the wish is a flag file the Mabox panels read; noctabox solid-panels moves the Noctalia panels that hang on the bar.
local M = {}

local note = nil
local busy = false

local function stateDir()
  local base = noctalia.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = noctalia.getenv("HOME") .. "/.local/state"
  end
  return base
end

local function isOn()
  return noctalia.readFile(stateDir() .. "/mabox-noctalia-ce/solid-panels") ~= nil
end

-- noctabox solid-panels sync keeps a marker file while a bar that is on has a background opacity below 1.
local function transparentBar()
  return noctalia.fileExists(stateDir() .. "/mabox-noctalia-ce/solid-panels.transparent")
end

local shown = nil -- whether the last render showed the card

-- The card is shown on a transparent bar, and while the switch is on so it can always be turned off.
function M.visible()
  shown = isOn() or transparentBar()
  return shown
end

-- For the tick of an open window: true when a bar switch made the card come or go since the last render.
function M.changed()
  return (isOn() or transparentBar()) ~= shown
end

local function set(on, render)
  if busy then
    return
  end
  busy = true
  noctalia.runAsync({ "noctabox", "solid-panels", on and "on" or "off" }, function(r)
    busy = false
    note = nil
    if r.exitCode ~= nil and r.exitCode ~= 0 then
      note = "Could not change the panels"
    end
    render()
  end)
end

-- Opening the panel brings the three Noctalia panels in line with the bars that are on now.
function M.sync(render)
  noctalia.runAsync({ "noctabox", "solid-panels", "sync" }, function()
    render()
  end)
end

function M.rows(render)
  local on = isOn()
  return {
    ui.label({ text = "Panels hang on the bar: a transparent bar makes them transparent. Solid keeps them filled while a transparent bar is on. Applies the next time a panel opens.", color = "on_surface_variant", fontSize = 12, maxLines = 4 }),
    ui.row({ gap = 8, align = "center" }, {
      ui.toggle({ key = "sp-t" .. (on and "1" or "0"), checked = on, onChange = function() set(not on, render) end }),
      ui.label({ text = "Solid panels", color = on and "primary" or "on_surface" }),
    }),
    note and ui.label({ text = note, color = "error", fontSize = 12 }) or ui.box({ height = 0 }),
  }
end

return M
