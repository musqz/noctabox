--!nonstrict
-- Post-its (noctabox postits) switched on in postits.conf: the Todo and Notes panels write their own entries; the agenda line is ours.
local M = {}

local CONF = (noctalia.getenv("HOME") or "") .. "/.config/mabox-noctalia-ce"

local function lines()
  local out = {}
  for l in string.gmatch(noctalia.readFile(CONF .. "/postits.conf") or "", "[^\n]+") do
    if string.match(l, "%S") then
      table.insert(out, l)
    end
  end
  return out
end

local function agendaOn()
  for _, l in ipairs(lines()) do
    if l == "agenda" then
      return true
    end
  end
  return false
end

local function setAgenda(on)
  local out = {}
  for _, l in ipairs(lines()) do
    if l ~= "agenda" then
      table.insert(out, l)
    end
  end
  if on then
    table.insert(out, "agenda")
  end
  noctalia.mkdirAll(CONF)
  noctalia.writeFile(CONF .. "/postits.conf", table.concat(out, "\n") .. (#out > 0 and "\n" or ""))
end

local VIEWERS = { { "", "Default" }, { "pix", "Pix" }, { "luciole", "Luciole" } }

local function viewerIndex()
  for _, l in ipairs(lines()) do
    local v = string.match(l, "^viewer (%S+)$")
    if v then
      for i, e in ipairs(VIEWERS) do
        if e[1] == v then
          return i
        end
      end
    end
  end
  return 1
end

local function stepViewer(d)
  local i = (viewerIndex() - 1 + d) % #VIEWERS + 1
  local out = {}
  for _, l in ipairs(lines()) do
    if not string.match(l, "^viewer ") then
      table.insert(out, l)
    end
  end
  if VIEWERS[i][1] ~= "" then
    table.insert(out, "viewer " .. VIEWERS[i][1])
  end
  noctalia.mkdirAll(CONF)
  noctalia.writeFile(CONF .. "/postits.conf", table.concat(out, "\n") .. (#out > 0 and "\n" or ""))
end

function M.rows(render)
  local on = agendaOn()
  return {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = "Agenda", flexGrow = 1, tooltip = "Show the next events from ~/caldir as a post-it (W-A-y)" }),
      ui.toggle({ key = "pi-agenda" .. (on and "1" or "0"), checked = on, onChange = function(v)
        setAgenda(v == true or v == "true")
        render()
      end }),
    }),
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = "Image opens in", flexGrow = 1, tooltip = "Click an image line in a post-it" }),
      ui.button({ key = "pi-view-less", glyph = "chevron-left", variant = "ghost", controlSize = "sm", onClick = function() stepViewer(-1) render() end }),
      ui.label({ text = VIEWERS[viewerIndex()][2], width = 70, fontWeight = "bold", color = "primary" }),
      ui.button({ key = "pi-view-more", glyph = "chevron-right", variant = "ghost", controlSize = "sm", onClick = function() stepViewer(1) render() end }),
    }),
    ui.label({ text = "Notes: On screen in Notes. Todo: click a filter twice.", color = "on_surface_variant", fontSize = 12 }),
  }
end

return M
