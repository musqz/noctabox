--!nonstrict
-- Keys: binds from `noctabox keys list --tsv`, grouped in cards; Basics, All or a search over everything.
local GROUP_ORDER = { "Panels", "Apps", "Windows", "Workspaces", "Desktop", "Capture", "Media", "Jump", "Tabdock", "labwc defaults", "Helpers", "Other" }

local kbd = require("./kbd.luau")
local logo = require("./celogo.luau")
local hotkey = require("./hotkey.luau")
local solid = require("./solid.luau")

return function(wide, stay)
  local KEEP = require("./keep.luau")
  local columns = 1
  local keyWidth = 190
  local binds = {}
  local mode = "basics"
  local profiles = {}
  local profile = ""
  local appBinds = {}
  local found = nil -- application keys matching the search, as { q, list }
  local MAX_RESULTS = 60 -- more rows than this exceed a callback's CPU budget
  local truncated = false
  local query = ""
  local failed = false
  local searchNonce = 0
  local render, loadApp, parseLines

  local function statePath()
    local dir = noctalia.pluginDataDir()
    return dir and dir .. "/mode" or nil
  end

  local function loadMode()
    local path = statePath()
    mode = path and string.match(noctalia.readFile(path) or "", "^all") and "all" or "basics"
  end

  -- A ui.input keeps its own text (value only seeds it), so emptying it takes a new key.
  local function clearSearch()
    if query ~= "" then
      query = ""
      searchNonce += 1
      kbd.clear() -- the new input only takes focus without a keyboard selection
    end
  end

  local function setMode(m)
    mode = m
    local path = statePath()
    if path then
      noctalia.mkdirAll(noctalia.pluginDataDir())
      noctalia.writeFile(path, m .. "\n")
    end
    render()
  end

  local function setProfile(name)
    profile = name
    clearSearch()
    render()
    loadApp()
  end

  local function parseProfiles(text)
    profiles = {}
    for line in string.gmatch(text, "[^\n]+") do
      local name, kind, source = string.match(line, "^(.-)\t(.-)\t(.*)$")
      if name and kind == "groups" then
        local set = {}
        for g in string.gmatch(source, "[^+]+") do
          set[g] = true
        end
        table.insert(profiles, { name = name, groups = set })
      elseif name and kind == "app" then
        table.insert(profiles, { name = name, app = source })
      end
    end
  end

  local function activeProfile()
    for _, p in ipairs(profiles) do
      if p.name == profile then
        return p
      end
    end
    return nil
  end

  local function activeGroups()
    local p = activeProfile()
    return p and p.groups
  end

  -- App lists are read once per open; render() runs again when they arrive.
  loadApp = function()
    local p = activeProfile()
    if not p or not p.app or appBinds[p.app] then
      return
    end
    local app = p.app
    noctalia.runAsync({ "noctabox", "keys", "app", app, "--tsv" }, function(result)
      appBinds[app] = result.exitCode == 0 and parseLines(result.stdout or "") or {}
      render()
    end)
  end

  -- A search outside an application profile looks through every application too.
  -- awk filters: matching every key in Luau exceeds a callback's CPU budget.
  local function searchApps(q)
    -- "ctrl shift" also matches the Ctrl+Shift of the list
    local filter = [[noctabox keys apps --tsv | awk -F'\t' 'BEGIN { a = ARGV[1]; b = ARGV[2]; max = ARGV[3]; ARGC = 1 }
      { h = tolower($1 " " $2 " " $3 " " $4 " " $6); if (index(h, a) || index(h, b)) { print; if (++n >= max + 0) exit } }' "$@"]]
    noctalia.runAsync({ "sh", "-c", filter, "sh", q, (string.gsub(q, " ", "+")), tostring(MAX_RESULTS + 1) }, function(result)
      if q ~= string.lower(noctalia.string.trim(query)) then
        return
      end
      found = { q = q, list = parseLines(result.stdout or "") }
      for _, b in ipairs(found.list) do
        b.app = true
      end
      render()
    end)
  end

  parseLines = function(text)
    local list = {}
    for line in string.gmatch(text, "[^\n]+") do
      local f = {}
      for part in string.gmatch(line .. "\t", "(.-)\t") do
        table.insert(f, part)
      end
      if #f >= 8 then
        local mods = {}
        for m in string.gmatch(f[2], "[^+]+") do
          table.insert(mods, m)
        end
        table.insert(list, { spec = f[1], mods = mods, key = f[3], group = f[4], basic = f[5] == "1", desc = f[6], command = f[7], run = f[8] == "1" })
      end
    end
    return list
  end

  local function parse(text)
    binds = parseLines(text)
  end

  local function matches(b, q)
    local hay = string.lower(table.concat(b.mods, " ") .. " " .. b.key .. " " .. b.spec .. " " .. b.desc .. " " .. b.command .. " " .. b.group)
    return string.find(hay, q, 1, true) ~= nil
  end

  local function visible()
    local q = string.lower(noctalia.string.trim(query))
    local groups, order = {}, {}
    local only = activeGroups()
    local source = binds
    local p = activeProfile()
    if p and p.app then
      source = appBinds[p.app] or {}
    elseif q ~= "" and found then -- older results stay, filtered again, until the new ones arrive
      source = {}
      for _, b in ipairs(binds) do
        table.insert(source, b)
      end
      for _, b in ipairs(found.list) do
        table.insert(source, b)
      end
    end
    local count = 0
    truncated = false
    for _, b in ipairs(source) do
      local show
      if q ~= "" then
        -- found.list is already filtered by awk
        show = (b.app and found.q == q) or matches(b, q)
        if show and count >= MAX_RESULTS then
          truncated = true
          show = false
        elseif show then
          count += 1
        end
      elseif p and p.app then
        show = true
      else
        show = (mode == "all" or b.basic) and (only == nil or only[b.group] == true)
      end
      if show then
        if not groups[b.group] then
          groups[b.group] = {}
          table.insert(order, b.group)
        end
        table.insert(groups[b.group], b)
      end
    end
    local rank = {}
    for i, g in ipairs(GROUP_ORDER) do
      rank[g] = i
    end
    table.sort(order, function(a, b)
      return (rank[a] or 99) < (rank[b] or 99)
    end)
    return groups, order
  end

  local function run(b)
    if not b.run then
      return
    end
    panel.close()
    noctalia.runAsync({ "setsid", "-f", "sh", "-c", b.command })
  end

  local function copyCommand(b)
    -- wl-copy sets the live selection; copyToClipboard only reaches the history.
    noctalia.runAsync({ "wl-copy", "--", b.command }, function(result)
      if result.exitCode == 0 then
        noctalia.notify("Command copied", b.command)
      else
        noctalia.copyToClipboard(b.command, "text/plain")
        noctalia.notify("Command added to clipboard history", "Install wl-clipboard to paste it directly")
      end
    end)
  end

  -- Region of a snap bind as x, y, width, height in percent of the screen (W-KP: the first press, the regions of rc.xml),
  -- and the command the panel shows for it; a bind rebound to something else gets no picture.
  local SNAP = {
    ["W-KP_7"] = { 0, 0, 50, 50, "If" }, ["W-KP_8"] = { 0, 0, 100, 50, "If" }, ["W-KP_9"] = { 50, 0, 50, 50, "If" },
    ["W-KP_4"] = { 0, 0, 50, 100, "If" }, ["W-KP_5"] = { 0, 0, 100, 100, "If" }, ["W-KP_6"] = { 50, 0, 50, 100, "If" },
    ["W-KP_1"] = { 0, 50, 50, 50, "If" }, ["W-KP_2"] = { 0, 50, 100, 50, "If" }, ["W-KP_3"] = { 50, 50, 50, 50, "If" },
    ["W-A-1"] = { 0, 0, 50, 100, "SnapToEdge left" }, ["W-A-2"] = { 50, 0, 50, 100, "SnapToEdge right" },
    ["W-A-3"] = { 0, 0, 50, 50, "SnapToEdge up-left" }, ["W-A-4"] = { 50, 0, 50, 50, "SnapToEdge up-right" },
    ["W-A-5"] = { 0, 50, 50, 50, "SnapToEdge down-left" }, ["W-A-6"] = { 50, 50, 50, 50, "SnapToEdge down-right" },
    ["W-A-7"] = { 0, 0, 100, 100, "Maximize" },
  }

  -- Umbriel: the same regions by command (window-set-region, maximize)
  local SNAP_UM = {
    ["window-set-region left"] = { 0, 0, 50, 100 }, ["window-set-region right"] = { 50, 0, 50, 100 },
    ["window-set-region top"] = { 0, 0, 100, 50 }, ["window-set-region bottom"] = { 0, 50, 100, 50 },
    ["window-set-region top_left"] = { 0, 0, 50, 50 }, ["window-set-region top_right"] = { 50, 0, 50, 50 },
    ["window-set-region bottom_left"] = { 0, 50, 50, 50 }, ["window-set-region bottom_right"] = { 50, 50, 50, 50 },
    ["window-toggle-maximize"] = { 0, 0, 100, 100 }, ["window-toggle-maximize-to-edges"] = { 0, 0, 100, 100 },
  }

  -- A small screen with the target area filled. Sizes are in pixels (the regions are halves or the whole screen).
  local SCREEN_W, SCREEN_H = 28, 16
  local function snapPreview(b, id)
    local r = SNAP[b.spec]
    if not r or b.command ~= r[5] then
      r = SNAP_UM[b.command]
    end
    if not r then
      return nil
    end
    local function parts(from, size)
      return { from, size, 100 - from - size }
    end
    local cols, rows = parts(r[1], r[3]), parts(r[2], r[4])
    local lines = {}
    for ri, rh in ipairs(rows) do
      if rh > 0 then
        local h = math.floor(SCREEN_H * rh / 100 + 0.5)
        local cells = {}
        for ci, cw in ipairs(cols) do
          if cw > 0 then
            local w = math.floor(SCREEN_W * cw / 100 + 0.5)
            table.insert(cells, ui.box({ key = id .. "s" .. ri .. ci, width = w, height = h, fill = (ri == 2 and ci == 2) and "primary" or nil }))
          end
        end
        table.insert(lines, ui.row({ key = id .. "r" .. ri, gap = 0 }, cells))
      end
    end
    return ui.column({ key = id .. "snap", gap = 0, radius = 3, fill = "surface_variant", border = "outline", borderWidth = 1 }, lines)
  end

  local function chips(b, id)
    local items = {}
    local parts = {}
    for _, m in ipairs(b.mods) do
      table.insert(parts, m)
    end
    table.insert(parts, b.key)
    for _, p in ipairs(parts) do
      table.insert(items, ui.row({ fill = "surface_variant", radius = 4, padding = 3 }, { ui.label({ text = p, fontSize = 11 }) }))
    end
    local preview = snapPreview(b, id)
    if preview then
      table.insert(items, ui.box({ flexGrow = 1 }))
      table.insert(items, preview)
    end
    return ui.row({ gap = 3, align = "center", width = keyWidth }, items)
  end

  local function twoLines(b)
    return (mode == "all" or noctalia.string.trim(query) ~= "") and b.command ~= "" and b.command ~= b.desc
  end

  local function bindRow(b, id, y, x, n)
    kbd.stop(id, y, x, b.run and function() run(b) end or nil)
    local line = { ui.label({ text = b.desc, flexGrow = 1, fontSize = 12 }) }
    if twoLines(b) then
      line = { ui.column({ gap = 0, flexGrow = 1 }, {
        ui.label({ text = b.desc, fontSize = 12 }),
        ui.label({ text = b.command, fontSize = 10, color = "on_surface_variant" }),
      }) }
    end
    return ui.row({ key = id, gap = 8, align = "center", padding = 3, radius = 8, fill = n % 2 == 0 and "on_surface/0.08" or "on_surface/0", border = "primary", borderWidth = kbd.sel(id) and 3 or 0 }, {
      chips(b, id),
      line[1],
      b.command ~= "" and ui.button({ glyph = "copy", variant = "ghost", controlSize = "sm", tooltip = "Copy command", onClick = function() copyCommand(b) end }) or ui.spacer({ width = 32 }),
      b.run and ui.button({ glyph = "player-play", variant = "ghost", controlSize = "sm", tooltip = b.command, onClick = function() run(b) end }) or ui.spacer({ width = 32 }),
    })
  end

  local function body()
    local groups, order = visible()
    local p = activeProfile()
    local appView = p ~= nil and p.app ~= nil
    if appView and not appBinds[p.app] then
      return { ui.label({ text = "Loading", color = "on_surface_variant" }) }
    end
    if #binds == 0 and not appView then
      return { ui.label({ text = failed and "Could not read the keybinds" or "No keybinds found", color = "on_surface_variant" }) }
    end
    if #order == 0 then
      return { ui.label({ text = "Nothing matches", color = "on_surface_variant" }) }
    end
    -- Shortest column gets the next card.
    local cols, heights = {}, {}
    for i = 1, columns do
      cols[i], heights[i] = {}, 0
    end
    for _, g in ipairs(order) do
      local at = 1
      for i = 2, columns do
        if heights[i] < heights[at] then
          at = i
        end
      end
      local rows = { ui.label({ text = g, fontSize = 13 }) }
      local y = heights[at] + 1
      for n, b in ipairs(groups[g]) do
        table.insert(rows, bindRow(b, "b" .. g .. n .. b.spec, y, at, n))
        y = y + (twoLines(b) and 1.7 or 1)
      end
      table.insert(cols[at], ui.column({ fill = "surface_variant", radius = 10, padding = 10, gap = 4, border = "primary", borderWidth = 1 }, rows))
      heights[at] = y + 1
    end
    local out = {}
    for i = 1, columns do
      table.insert(out, ui.column({ gap = 8, flexGrow = 1, flexBasis = 0 }, cols[i]))
    end
    local list = { ui.row({ gap = 8, align = "start" }, out) }
    if truncated then
      table.insert(list, ui.label({ text = "More matches, type more to narrow down", fontSize = 11, color = "on_surface_variant" }))
    end
    return list
  end

  local function sidebar(searching)
    local current = activeProfile()
    local items, y = {}, 0
    local function entry(id, label, active, action)
      y += 1
      local sid = "s" .. id
      kbd.stop(sid, y, -1, action)
      table.insert(items, ui.row({ key = sid, padding = 3, radius = 8, border = "primary", borderWidth = kbd.sel(sid) and 3 or 0 }, {
        ui.button({ text = label, variant = (not searching and active) and "primary" or "ghost", controlSize = "sm", flexGrow = 1, onClick = action }),
      }))
    end
    entry("all", "All binds", current == nil, function() setProfile("") end)
    for _, p in ipairs(profiles) do
      if not p.app then
        entry("g" .. p.name, p.name, current == p, function() setProfile(p.name) end)
      end
    end
    local apps = {}
    for _, p in ipairs(profiles) do
      if p.app then
        table.insert(apps, p)
      end
    end
    table.sort(apps, function(a, b)
      return string.lower(a.name) < string.lower(b.name)
    end)
    if #apps > 0 then
      table.insert(items, ui.label({ text = "Applications", fontSize = 11, color = "on_surface_variant" }))
    end
    for _, p in ipairs(apps) do
      entry("a" .. p.name, p.name, current == p, function() setProfile(p.name) end)
    end
    return ui.column({ width = 170, height = 502, gap = 2 }, { ui.scroll({ flexGrow = 1, key = "side", revealKey = kbd.reveal() }, { ui.column({ gap = 2 }, items) }) })
  end

  render = function()
    kbd.begin()
    local searching = noctalia.string.trim(query) ~= ""
    local content = body() -- registers the stops that reveal() and the input focus check
    panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 8, padding = 12, height = 592 }, {
      ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
        logo(),
        ui.label({ text = "Keys" }),
        ui.label({ text = hotkey("noctabox/keys:keys"), color = "outline_variant", flexGrow = 1 }),
        ui.button({ glyph = "x", variant = "outline", controlSize = "sm", tooltip = "Close", onClick = function() panel.close() end }),
      }),
      ui.row({ gap = 6, align = "center" }, {
        ui.input({
          key = "search" .. searchNonce,
          value = query,
          focus = kbd.reveal() == nil,
          placeholder = "search key, action or command",
          controlSize = "sm",
          flexGrow = 1,
          onChange = function(text)
            query = text
            local p = activeProfile()
            if noctalia.string.trim(text) ~= "" and not (p and p.app) then
              searchApps(string.lower(noctalia.string.trim(text)))
            end
            render()
          end,
        }),
        ui.button({ key = "sclear", glyph = "backspace", variant = "ghost", controlSize = "sm", enabled = query ~= "", tooltip = "Clear the search", onClick = function()
          clearSearch()
          render()
        end }),
        ui.button({ text = "Basics", variant = (not searching and mode == "basics") and "primary" or "ghost", controlSize = "sm", onClick = function() clearSearch() setMode("basics") end }),
        ui.button({ text = "All", variant = (not searching and mode == "all") and "primary" or "ghost", controlSize = "sm", onClick = function() clearSearch() setMode("all") end }),
        KEEP("keys", "keys-wide", "keys-wide-keep", stay),
      }),
      ui.row({ gap = 8, flexGrow = 1 }, {
        #profiles > 0 and sidebar(searching) or ui.spacer({ width = 0 }),
        ui.scroll({ flexGrow = 1, key = "list", revealKey = kbd.reveal() }, content),
      }),
    }))
  end

  local function onKey(chord)
    if chord == "alt+s" then
      kbd.clear()
      searchNonce += 1
      render()
    elseif kbd.key(chord) == "moved" then
      render()
    end
  end

  return function()
    -- W-k and /keys still target the compact id; there is only the wide panel.
    if not wide then
      panel.close()
      noctalia.runAsync({ "noctalia", "msg", "panel-toggle", "noctabox/keys:keys-wide" })
      return
    end
    loadMode()
    profile = ""
    kbd.clear()
    clearSearch()
    failed = false
    binds = {}
    appBinds = {}
    found = nil
    render()
    noctalia.runAsync({ "noctabox", "keys", "profiles", "--tsv" }, function(result)
      if result.exitCode == 0 then
        parseProfiles(result.stdout or "")
        render()
        loadApp()
      end
    end)
    noctalia.runAsync({ "noctabox", "keys", "list", "--tsv" }, function(result)
      if result.exitCode ~= 0 then
        failed = true
      else
        parse(result.stdout or "")
      end
      render()
    end)
  end, onKey
end
