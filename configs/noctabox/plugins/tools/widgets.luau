--!nonstrict
-- Dropdown with one switch per desktop widget; noctabox widget does the work.

local rows = {}
local loaded = false

local logo = require("./lib/celogo.luau")
local solid = require("./lib/solid.luau")

local function label(name)
  return name == "today" and "Todo today" or (string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2))
end

local render

local function load()
  noctalia.runAsync({ "noctabox", "widget", "list" }, function(r)
    rows = {}
    local at = {}
    for line in string.gmatch(r.stdout or "", "[^\n]+") do
      local name, state = string.match(line, "^%S-:?([^:%s]+) %((%a+)%)$")
      if name then
        if not at[name] then
          at[name] = #rows + 1
          table.insert(rows, { name = name, on = false })
        end
        rows[at[name]].on = rows[at[name]].on or state == "on"
      end
    end
    loaded = true
    render()
  end)
end

render = function()
  local body = {
    ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
      logo(),
      ui.label({ text = "noctabox widgets", flexGrow = 1 }),
      ui.button({ glyph = "x", variant = "outline", controlSize = "sm", tooltip = "Close", onClick = function() panel.close() end }),
    }),
  }
  local list = {}
  for _, w in ipairs(rows) do
    table.insert(list, ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = label(w.name), flexGrow = 1, color = "on_surface" }),
      ui.toggle({ checked = w.on, onChange = function(v)
        local want = v == true or v == "true"
        w.on = want
        noctalia.runAsync({ "noctabox", "widget", want and "on" or "off", w.name }, function() load() end)
      end }),
    }))
  end
  if loaded and #list == 0 then
    list = { ui.label({ text = "No desktop widgets yet. Add one with Edit layout.", color = "on_surface" }) }
  end
  if #list > 0 then
    body[#body + 1] = ui.column({ gap = 8, fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, list)
  end
  body[#body + 1] = ui.button({
    text = "Edit layout",
    variant = "outline",
    controlSize = "sm",
    onClick = function()
      panel.close()
      noctalia.runAsync({ "noctalia", "msg", "desktop-widgets-toggle-edit" })
    end,
  })
  panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 8, padding = 12 }, body))
end

function onOpen()
  render()
  load()
end
