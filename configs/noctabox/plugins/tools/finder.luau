--!nonstrict
-- /nb: open the noctabox panels. Pinned entries go through noctabox pinned, which picks the saved side.

local TOOLS = {
  { id = "colors", title = "Colors", glyph = "palette", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/colors:picker" }, pinned = "colors" },
  { id = "notes", title = "Notes", glyph = "notes", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/notes:main" }, pinned = "notes" },
  { id = "todo", title = "Todo", glyph = "checklist", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/todo:main" } },
  { id = "install", title = "Install apps", glyph = "download", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/install:main" } },
  { id = "places", title = "Places", glyph = "folder", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/places:main" }, pinned = "places" },
  { id = "status", title = "Status", glyph = "activity", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/status:main" }, pinned = "status" },
  { id = "configs", title = "Config files", glyph = "file-settings", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/configs:main" }, pinned = "configs" },
  { id = "wallpaper", title = "Wallpaper folders", glyph = "photo", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/wallpaper-dirs:dirs" } },
  { id = "system", title = "System info", glyph = "device-desktop-analytics", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/system:system" } },
  { id = "cava", title = "Cava", glyph = "chart-bar", cmd = { "noctabox", "cava", "toggle" } },
  { id = "cava-settings", title = "Cava settings", glyph = "adjustments", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/cava:main" } },
  { id = "equalizer", title = "Equalizer", glyph = "adjustments-horizontal", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/equalizer:main" } },
  { id = "music", title = "Music", glyph = "music", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/music:player" } },
  { id = "recolor", title = "Recolor", glyph = "color-swatch", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/recolor:main" } },
  { id = "wallgen", title = "Wallgen", glyph = "sparkles", cmd = { "noctabox", "wallgen", "--panel" } },
  { id = "crypto", title = "Crypto", glyph = "currency-bitcoin", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/crypto:main" }, pinned = "crypto" },
  { id = "reset", title = "Reset configs", glyph = "restore", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/reset:main" } },
  { id = "widgets", title = "Widgets panel", glyph = "layout-dashboard", cmd = { "noctalia", "msg", "panel-toggle", "noctabox/tools:widgets" } },
  { id = "widget:sysinfo", title = "Widget: Sysinfo", glyph = "layout-dashboard", cmd = { "noctabox", "widget", "toggle", "sysinfo" } },
  { id = "widget:sys-info-graph", title = "Widget: Sys-info-graph", glyph = "layout-dashboard", cmd = { "noctabox", "widget", "toggle", "sys-info-graph" } },
  { id = "widget:info", title = "Widget: Info", glyph = "layout-dashboard", cmd = { "noctabox", "widget", "toggle", "info" } },
  { id = "widget:polaroids", title = "Widget: Polaroids", glyph = "layout-dashboard", cmd = { "noctabox", "widget", "toggle", "polaroids" } },
  { id = "widget:today", title = "Widget: Todo today", glyph = "layout-dashboard", cmd = { "noctabox", "widget", "toggle", "today" } },
  { id = "widget:edit", title = "Widgets: edit layout", glyph = "layout-dashboard", cmd = { "noctalia", "msg", "desktop-widgets-toggle-edit" } },
}

local ENTRIES = {}
for _, t in ipairs(TOOLS) do
  table.insert(ENTRIES, { id = t.id, title = t.title, glyph = t.glyph, cmd = t.cmd })
  if t.pinned then
    table.insert(ENTRIES, { id = t.id .. ":pinned", title = t.title .. " pinned", glyph = "pin", cmd = { "noctabox", "pinned", t.pinned } })
  end
end

function onQuery(text)
  local q = noctalia.string.trim(text or "")
  local rows = {}
  for i, e in ipairs(ENTRIES) do
    local score = 1000 - i
    if q ~= "" then
      score = noctalia.fuzzyScore(q, e.title)
    end
    if score ~= nil then
      table.insert(rows, { id = e.id, title = e.title, subtitle = "noctabox", glyph = e.glyph, score = score })
    end
  end
  if #rows == 0 then
    rows[1] = { id = "", title = "Nothing matches '" .. q .. "'", glyph = "mood-empty" }
  end
  launcher.setResults(text, rows)
end

-- The short sleep lets the launcher close first; it holds the one normal panel slot.
function onActivate(id)
  for _, e in ipairs(ENTRIES) do
    if e.id == id then
      local argv = { "sh", "-c", 'sleep 0.2; exec "$@"', "sh" }
      for _, a in ipairs(e.cmd) do
        table.insert(argv, a)
      end
      noctalia.runAsync(argv)
      return
    end
  end
end
