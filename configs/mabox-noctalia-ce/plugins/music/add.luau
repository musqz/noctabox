--!nonstrict
-- Add a track to the noctabox-music CSV: the form lives in lib/addtrack.luau.

local csv = require("./lib/csv.luau")
local solid = require("./lib/solid.luau")
local addtrack = require("./lib/addtrack.luau")

local function render()
  local body = { ui.row({ align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, { ui.label({ text = "Add track", fontSize = 16 }) }) }
  for _, w in ipairs(addtrack.view(function() panel.close() end)) do
    table.insert(body, w)
  end
  panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 8, padding = 12 }, body))
end

function onOpen()
  addtrack.open(render, function() panel.close() end)
  render()
  csv.list(function(list)
    if not list then
      addtrack.setStatus("Could not read the playlist")
      render()
      return
    end
    addtrack.setCats(list)
    render()
  end)
  addtrack.start()
end
