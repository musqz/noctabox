--!nonstrict
-- Monitor that noctabox tile moves the tiled windows to: "monitor NAME" in tile.conf; empty = the monitor of the first window.
local M = {}

local CONF = (noctalia.getenv("HOME") or "") .. "/.config/mabox-noctalia-ce/tile.conf"

local outputs = {}
local probed = false
local ready = false

local function current()
  return string.match(noctalia.readFile(CONF) or "", "monitor%s+(%S+)") or ""
end

local function choices()
  local list = { "" }
  local cur = current()
  local seen = cur == ""
  for _, o in ipairs(outputs) do
    table.insert(list, o)
    if o == cur then
      seen = true
    end
  end
  if not seen then
    table.insert(list, cur)
  end
  return list
end

local function label(name)
  return name == "" and "Follow window" or name
end

local function step(d)
  if not ready then
    return
  end
  local list = choices()
  local cur = current()
  local at = 1
  for i, n in ipairs(list) do
    if n == cur then
      at = i
    end
  end
  local new = list[(at - 1 + d) % #list + 1]
  noctalia.mkdirAll(string.match(CONF, "^(.*)/[^/]*$"))
  noctalia.writeFile(CONF, new == "" and "" or ("monitor " .. new .. "\n"))
end

function M.rows(render)
  if not probed then
    probed = true
    noctalia.runAsync({ "sh", "-c", "wlr-randr 2>/dev/null | sed -n 's/^\\([^ ][^ ]*\\) .*/\\1/p'" }, function(result)
      outputs = {}
      ready = true
      for l in string.gmatch(result.stdout or "", "[^\n]+") do
        table.insert(outputs, l)
      end
      render()
    end)
  end
  return {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = "Monitor", flexGrow = 1, tooltip = "Where noctabox tile puts the windows. Follow window: the monitor of the first window" }),
      ui.button({ key = "tile-less", glyph = "chevron-left", variant = "ghost", controlSize = "sm", onClick = function() step(-1) render() end }),
      ui.label({ text = label(current()), width = 110, fontWeight = "bold", color = "primary" }),
      ui.button({ key = "tile-more", glyph = "chevron-right", variant = "ghost", controlSize = "sm", onClick = function() step(1) render() end }),
    }),
  }
end

return M
