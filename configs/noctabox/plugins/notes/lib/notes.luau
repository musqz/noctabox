--!nonstrict
-- Notes: one .md file per note, so a synced folder rarely conflicts.
-- Folder: <plugin data dir>/notes, or the path written in <plugin data dir>/path.

local pinSide = require("./side.luau")
local logo = require("./celogo.luau")
local hotkey = require("./hotkey.luau")
local solid = require("./solid.luau")

return function(pinned)
local COLORS = {
  { name = "red", hex = "#e5534b" },
  { name = "orange", hex = "#f0883e" },
  { name = "yellow", hex = "#d4a72c" },
  { name = "green", hex = "#57ab5a" },
  { name = "teal", hex = "#22a08c" },
  { name = "cyan", hex = "#5fd0ee" },
  { name = "blue", hex = "#539bf5" },
  { name = "purple", hex = "#986ee2" },
  { name = "pink", hex = "#e275ad" },
}
local COLOR_HEX = {}
for _, c in ipairs(COLORS) do
  COLOR_HEX[c.name] = c.hex
end

local query = ""
local searchNonce = 0
local notes = {}
local colorFilter = {}
local cursorId = nil
local dotCursor = 0
local itemRow = 1
local itemIdx = 1
local zone = "list"
local focusSearch = false
local editField = "body"
local editNonce = 0
local editHead = 1
local colorIdx = 1
local lastColor = nil
local topCursor = 1
local sideCursor = 1
local selCursor = 1
local current = nil
local expanded = {}
local selecting = false
local moving = false -- arrows on every row
local recolor = false -- select mode with colour dots instead of move and delete
local recolorPick -- set below applyColor: a dot click in recolor mode
local selected = {}
local confirming = false
local lastSnapshot = {}
local NOTES = nil
local render

-- Click on a note: edit it ("editor") or show the text in the list ("list"); kept in the plugin data dir.
local openMode = "editor"

local function modePath()
  local dir = noctalia.pluginDataDir()
  return dir and (dir .. "/mode")
end

local function root()
  local dir = noctalia.pluginDataDir()
  if not dir then
    return nil
  end
  local raw = noctalia.readFile(dir .. "/path")
  raw = raw and noctalia.string.trim(raw) or ""
  if raw ~= "" then
    return (string.gsub(raw, "/+$", ""))
  end
  return dir .. "/notes"
end

local function uniqueName(dir, ext)
  while true do
    local name = noctalia.formatTime("%Y%m%d-%H%M%S") .. "-" .. math.random(1000, 9999) .. ext
    if not noctalia.fileExists(dir .. "/" .. name) then
      return name
    end
  end
end

local function prettyDate(name)
  local y, mo, d, h, mi = string.match(name, "^(%d%d%d%d)(%d%d)(%d%d)%-(%d%d)(%d%d)")
  return y and `{y}-{mo}-{d} {h}:{mi}` or ""
end

-- Monotonic in time and small enough for repeated midpoints; notes without "order:" sort by it.
local function stampKey(name)
  local y, mo, d, h, mi, sec = string.match(name, "^(%d%d%d%d)(%d%d)(%d%d)%-(%d%d)(%d%d)(%d%d)")
  if not y then
    return 0
  end
  return ((tonumber(y) - 2000) * 372 + (tonumber(mo) - 1) * 31 + tonumber(d) - 1) * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(sec)
end

local function matches(hay, q)
  hay = string.lower(hay)
  for term in string.gmatch(string.lower(q), "%S+") do
    if not string.find(hay, term, 1, true) then
      return false
    end
  end
  return true
end

local function hashtags(tags)
  local out = {}
  for w in string.gmatch(tags, "[^%s#]+") do
    table.insert(out, "#" .. w)
  end
  return table.concat(out, " ")
end

local function noteHay(n)
  return (n.name or "") .. " " .. n.body .. " " .. hashtags(n.tags) .. " " .. prettyDate(n.id)
end

local function isFiltered()
  return query ~= "" or next(colorFilter) ~= nil
end

-- Ticked colors narrow the list to those colors; none ticked shows every note.
local function visible(n)
  if next(colorFilter) ~= nil and not (n.color and colorFilter[n.color]) then
    return false
  end
  return matches(noteHay(n), query)
end

-- Header lines "title:", "tags:", "color:", "screen:" and "order:" (a legacy "favorite:" line is skipped) end at the first other line; a blank line there is the separator.
local function parseNote(raw)
  raw = string.gsub(raw, "\r\n", "\n")
  local note = { tags = "" }
  local pos = 1
  while pos <= #raw do
    local nl = string.find(raw, "\n", pos, true)
    local line = string.sub(raw, pos, (nl or #raw + 1) - 1)
    local key, value = string.match(line, "^(%a+):%s*(.*)$")
    if key == "title" then
      note.name = value
    elseif key == "tags" then
      note.tags = value
    elseif key == "order" then
      note.order = tonumber(value)
    elseif key == "favorite" then
      -- legacy line, dropped on the next save
    elseif key == "color" then
      note.color = COLOR_HEX[value] and value or nil
    elseif key == "screen" then
      note.screen = value == "true"
    else
      if line == "" and nl then
        pos = nl + 1
      end
      break
    end
    pos = (nl or #raw) + 1
  end
  note.body = string.sub(raw, pos)
  return note
end

local function titleOf(body)
  for line in string.gmatch(body, "[^\r\n]+") do
    local t = noctalia.string.trim((string.gsub(line, "^[#%s]+", "")))
    if t ~= "" then
      return t
    end
  end
  return "(empty)"
end

local function displayTitle(n)
  local name = noctalia.string.trim(n.name or "")
  if name ~= "" then
    return name
  end
  return titleOf(n.body)
end

local function saveNote(n)
  local head = ""
  local name = noctalia.string.trim(n.name or "")
  if name ~= "" then
    head = "title: " .. string.gsub(name, "[\r\n]", " ") .. "\n"
  end
  head = head .. "tags: " .. string.gsub(n.tags, "[\r\n]", " ") .. "\n"
  if n.color then
    head = head .. "color: " .. n.color .. "\n"
  end
  if n.screen then
    head = head .. "screen: true\n"
  end
  if n.order then
    head = head .. string.format("order: %.6f\n", n.order)
  end
  head = head .. "\n"
  noctalia.mkdirAll(NOTES)
  noctalia.writeFile(NOTES .. "/" .. n.id, head .. n.body)
  local info = noctalia.fileInfo(NOTES .. "/" .. n.id)
  if info then
    lastSnapshot[NOTES .. "/" .. n.id] = info.mtime
  end
end

local function loadNotes()
  notes = {}
  local entries = noctalia.listDir(NOTES)
  for _, name in ipairs(entries or {}) do
    if string.match(name, "%.md$") then
      local raw = noctalia.readFile(NOTES .. "/" .. name)
      if raw then
        local n = parseNote(raw)
        n.id = name
        n.key = n.order or stampKey(name)
        n.title = displayTitle(n)
        table.insert(notes, n)
      end
    end
  end
  table.sort(notes, function(a, b)
    if a.key ~= b.key then
      return a.key > b.key
    end
    return a.id > b.id
  end)
end

-- noctabox postits is a toggle: a second start ends the running one. Detached, or runAsync ends it after about 30 s.
local function togglePostits()
  noctalia.runAsync({ "setsid", "-f", "noctabox", "postits", "--front" })
end

local function reload()
  loadNotes()
  render()
end

local function createNote()
  -- A new note has no color, so an active filter or search would hide it again.
  colorFilter = {}
  query = ""
  searchNonce += 1
  noctalia.mkdirAll(NOTES)
  current = { id = uniqueName(NOTES, ".md"), tags = "", body = "", fresh = true }
  editField = "title"
  editNonce += 1
  saveNote(current)
  render()
end

-- Leaves the editor; an untouched new note is not kept.
local function finishEdit()
  if current and current.fresh and noctalia.string.trim(current.body) == "" and noctalia.string.trim(current.name or "") == "" then
    noctalia.removeFile(NOTES .. "/" .. current.id)
    lastSnapshot[NOTES .. "/" .. current.id] = nil
  end
  current = nil
  editField = "body"
  editHead = 1
  focusSearch = false
  loadNotes()
end

local function removeNote(id)
  noctalia.removeFile(NOTES .. "/" .. id)
  lastSnapshot[NOTES .. "/" .. id] = nil
  expanded[id] = nil
  selected[id] = nil
end

local function deleteNote()
  removeNote(current.id)
  current = nil
  editField = "body"
  editHead = 1
  focusSearch = false
  loadNotes()
  render()
end

local function copyNote(n)
  -- wl-copy sets the live selection; copyToClipboard only reaches the history.
  noctalia.runAsync({ "wl-copy", "--", n.body }, function(result)
    if result.exitCode ~= 0 then
      noctalia.copyToClipboard(n.body, "text/plain")
    end
    noctalia.notify("Note copied", n.title)
  end)
end

local function indexOf(list, id)
  for i, n in ipairs(list) do
    if n.id == id then
      return i
    end
  end
end

-- Moves the note to the slot before list[pos]; only that note's file changes.
local function placeNote(list, id, pos)
  local from = indexOf(list, id)
  if not from or pos == from or pos == from + 1 then
    return
  end
  local n = table.remove(list, from)
  if pos > from then
    pos -= 1
  end
  local above, below = list[pos - 1], list[pos]
  local key
  if above and below then
    key = (above.key + below.key) / 2
  elseif below then
    key = below.key + 1
  elseif above then
    key = above.key - 1
  end
  if key then
    n.order = key
    n.key = key
    saveNote(n)
  end
  table.insert(list, pos, n)
end

-- dir: "up", "down", "top" or "bottom"; every note in ids moves as a block.
local function moveNotes(ids, dir)
  local list = notes
  local order = {}
  for _, n in ipairs(list) do
    if ids[n.id] then
      table.insert(order, n.id)
    end
  end
  if dir == "up" then
    for _, id in ipairs(order) do
      local i = indexOf(list, id)
      if i > 1 and not ids[list[i - 1].id] then
        placeNote(list, id, i - 1)
      end
    end
  elseif dir == "down" then
    for k = #order, 1, -1 do
      local i = indexOf(list, order[k])
      if i < #list and not ids[list[i + 1].id] then
        placeNote(list, order[k], i + 2)
      end
    end
  elseif dir == "top" then
    for k = #order, 1, -1 do
      placeNote(list, order[k], 1)
    end
  else
    for _, id in ipairs(order) do
      placeNote(list, id, #list + 1)
    end
  end
  loadNotes()
  render()
end

local function resetControl()
  itemRow = 1
  itemIdx = selecting and 2 or 1
end

local function toggleMode()
  openMode = openMode == "editor" and "list" or "editor"
  local path = modePath()
  if path then
    noctalia.writeFile(path, openMode .. "\n")
  end
  expanded = {}
  render()
end

local function openMain(context)
  noctalia.runAsync({ "noctalia", "msg", "panel-open", "noctabox/notes:main", context or "list" })
end

local function toggleOpen(n)
  if pinned then
    openMain("edit:" .. n.id)
    return
  end
  if openMode == "list" then
    expanded[n.id] = not expanded[n.id] or nil
  else
    current = n
  end
  render()
end

local function toggleChecked(n)
  selected[n.id] = not selected[n.id] or nil
  confirming = false
  render()
end

local function setColor(n, name)
  n.color = n.color ~= name and name or nil
  if n.color then
    lastColor = n.color
  end
  saveNote(n)
  render()
end

local function rowArrows()
  return not selecting and not isFiltered() and moving
end

-- Keyboard stops of a note: the header buttons.
local function noteControls(n)
  local head = {}
  if selecting then
    table.insert(head, "select")
  end
  table.insert(head, "title")
  if not pinned then
    table.insert(head, "copy")
  end
  if rowArrows() then
    table.insert(head, "up")
    table.insert(head, "down")
  end
  return head, {}
end

local function currentControl(n)
  local head, acts = noteControls(n)
  local row = itemRow == 2 and #acts > 0 and acts or head
  return row[math.max(1, math.min(#row, itemIdx))]
end

-- Click the title to show or hide the full text; right click or the copy button copies it.
local function noteItem(key, n, detail)
  local open = not pinned and openMode == "list" and expanded[n.id]
  local onCursor = zone == "list" and cursorId == n.id
  local cur = onCursor and currentControl(n) or nil
  local head = {}
  if selecting then
    table.insert(head, ui.button({ key = "s" .. key, glyph = selected[n.id] and "square-check" or "square", variant = "ghost", controlSize = "sm", selected = cur == "select", tooltip = "Select", onClick = function() toggleChecked(n) end }))
  end
  if n.color then
    table.insert(head, ui.box({ width = 5, height = 22, radius = 2, fill = COLOR_HEX[n.color], tooltip = n.color }))
  end
  local buttons = {
    ui.button({
      key = "m" .. key,
      glyph = open and "chevron-down" or "note",
      text = n.title,
      variant = "ghost",
      contentAlign = "start",
      flexGrow = 1,
      selected = cur == "title",
      tooltip = (not pinned and openMode == "list") and "Click: show text, right click: copy" or "Click: edit, right click: copy",
      onClick = function() toggleOpen(n) end,
      onRightClick = function() copyNote(n) end,
    }),
    not pinned and ui.button({ glyph = "copy", variant = "ghost", controlSize = "sm", selected = cur == "copy", tooltip = "Copy", onClick = function() copyNote(n) end }) or nil,
  }
  for _, b in ipairs(buttons) do
    table.insert(head, b)
  end
  if pinned or selecting then
    table.insert(head, ui.row({ key = "pt" .. key, tooltip = n.screen and "Shown as a post-it on the desktop: click to remove it" or "Show this note as a post-it on the desktop", align = "center" }, {
      ui.toggle({ key = "ps" .. key .. (n.screen and "1" or "0"), checked = n.screen == true, onChange = function(v)
        n.screen = (v == true or v == "true") or nil
        saveNote(n)
        render()
      end }),
    }))
  end
  if rowArrows() then
    table.insert(head, ui.button({ glyph = "arrow-up", variant = "ghost", controlSize = "sm", selected = cur == "up", tooltip = "Move up", onClick = function() moveNotes({ [n.id] = true }, "up") end }))
    table.insert(head, ui.button({ glyph = "arrow-down", variant = "ghost", controlSize = "sm", selected = cur == "down", tooltip = "Move down", onClick = function() moveNotes({ [n.id] = true }, "down") end }))
  end
  local items = { ui.row({ gap = 4, align = "center" }, head) }
  if not pinned then
    table.insert(items, ui.label({ text = detail, fontSize = 11, color = "on_surface_variant", maxLines = 1 }))
  end
  if open then
    -- One text area that scrolls itself; the row estimate only sizes it, wrapping is the host's.
    local cols = 80
    local rows = 0
    for line in string.gmatch(n.body .. "\n", "([^\n]*)\n") do
      rows += math.max(1, math.ceil(#line / cols))
    end
    local height = math.min(260, math.max(80, rows * 20 + 16))
    table.insert(items, ui.column({ fill = "surface", radius = 4, padding = 6 }, {
      ui.input({ key = "x" .. n.id, value = n.body, multiline = true, frameVisible = false, height = height, onChange = function(text)
        n.body = text
        saveNote(n)
      end }),
    }))
    table.insert(items, ui.row({ gap = 6, align = "center" }, {
      ui.spacer({ flexGrow = 1 }),
      ui.button({ glyph = "pencil", text = "Edit", variant = "ghost", controlSize = "sm", onClick = function()
        current = n
        render()
      end }),
    }))
  end
  return ui.column({ key = key, gap = 4, padding = 8, radius = 6, fill = "surface_container", border = "primary", borderWidth = onCursor and 2 or 0 }, items)
end

local function noteRows()
  local rows = {}
  local list = {}
  for _, n in ipairs(notes) do
    if visible(n) then
      table.insert(list, n)
    end
  end
  for _, n in ipairs(list) do
    local detail = prettyDate(n.id)
    if n.tags ~= "" then
      detail = detail .. "  " .. hashtags(n.tags)
    end
    table.insert(rows, noteItem("n" .. n.id, n, detail))
    table.insert(rows, ui.spacer({ height = pinned and 2 or 6 }))
  end
  if #list == 0 then
    table.insert(rows, ui.label({ text = "No notes", color = "on_surface_variant" }))
  end
  return rows
end

-- Only colors in use (or ticked, so they can be unticked) get a dot.
local function dotColors()
  local used = {}
  for _, n in ipairs(notes) do
    if n.color then
      used[n.color] = true
    end
  end
  local out = {}
  for _, c in ipairs(COLORS) do
    if used[c.name] or colorFilter[c.name] then
      table.insert(out, c)
    end
  end
  return out
end

local function toggleColor(name)
  colorFilter[name] = not colorFilter[name] or nil
  selected = {}
  confirming = false
  render()
end

-- Under a dot of the pinned panel: every note of that color on the desktop as a post-it; when they all are, a click takes them all off.
local function colorAllOnScreen(name)
  local count, shown = 0, 0
  for _, n in ipairs(notes) do
    if n.color == name then
      count = count + 1
      if n.screen then
        shown = shown + 1
      end
    end
  end
  return count > 0 and shown == count
end

local function colorOnScreen(name)
  local all = colorAllOnScreen(name)
  for _, n in ipairs(notes) do
    if n.color == name then
      n.screen = (not all) or nil
      saveNote(n)
    end
  end
  render()
end

local function colorBar()
  local usedDots = dotColors()
  local dots = usedDots
  local inUse = {}
  for _, c in ipairs(usedDots) do
    inUse[c.name] = true
  end
  if recolor then
    dots = COLORS
  end
  if #dots == 0 then
    return nil
  end
  local any = next(colorFilter) ~= nil
  local cells = {}
  for i, c in ipairs(dots) do
    local on = colorFilter[c.name]
    local ring = zone == "dots" and i == dotCursor
    local small = recolor and not inUse[c.name]
    local size = ring and 24 or (small and 10 or 18)
    local dot = { key = "cf" .. c.name, width = size, height = size, radius = size // 2, fill = c.hex, border = "on_surface", borderWidth = ring and 3 or (on and 2 or 0), opacity = (on or not any) and 1 or 0.4, onClick = function() toggleColor(c.name) end }
    if recolor then
      dot.borderWidth = 0
      dot.opacity = 1
      dot.onClick = function() recolorPick(c.name) end
    end
    local desk = colorAllOnScreen(c.name)
    local under = small and ui.box({ key = "cs" .. c.name, width = 14, height = 16 }) or (pinned or selecting) and ui.button({
      key = "cd" .. c.name .. (desk and "1" or "0"),
      glyph = desk and "minus" or "circle-filled",
      glyphSize = 8,
      width = 28,
      height = 16,
      variant = "ghost",
      controlSize = "sm",
      tooltip = desk and ("All " .. c.name .. " notes are on the desktop: click to remove them") or ("Show all " .. c.name .. " notes on the desktop as post-its"),
      onClick = function() colorOnScreen(c.name) end,
    }) or ui.box({ key = "cu" .. c.name, width = 14, height = 2, radius = 1, fill = "on_surface", opacity = on and 1 or 0 })
    table.insert(cells, ui.column({ gap = 3, align = "center" }, {
      ui.box(dot),
      under,
    }))
  end
  return ui.row({ gap = (pinned or selecting) and 4 or 8, align = "center" }, cells)
end

local function searchBox()
  return ui.input({
    key = "search" .. searchNonce,
    focus = focusSearch,
    value = query,
    placeholder = "search words, #tag or date",
    controlSize = "sm",
    onChange = function(text)
      query = text
      selected = {}
      confirming = false
      render()
    end,
  })
end

-- alt+1..9 pick a color in the same order, alt+0 clears it.
local function editorDots(n)
  local cells = {}
  for i, c in ipairs(COLORS) do
    local on = n.color == c.name
    local ring = editField == "colors" and colorIdx == i
    local size = ring and 28 or (on and 24 or 18)
    local dim = n.color and not on and not ring
    table.insert(cells, ui.box({ key = "ec" .. c.name, width = size, height = size, radius = size // 2, fill = c.hex, opacity = dim and 0.45 or 1, border = ring and "primary" or "on_surface", borderWidth = (ring or on) and 3 or 0, tooltip = (on and "Clear " or "") .. c.name .. " (alt+" .. i .. ")", onClick = function() setColor(n, c.name) end }))
  end
  return cells
end

local function editor()
  local n = current
  local items = {
    ui.row({ gap = 6, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
      ui.button({ glyph = "arrow-left", text = "Back", variant = "outline", controlSize = "sm", selected = editField == "head" and editHead == 1, onClick = function()
        finishEdit()
        render()
      end }),
      ui.label({ text = prettyDate(n.id), color = "on_surface_variant" }),
      ui.spacer({ flexGrow = 1 }),
      ui.button({ glyph = "copy", text = "Copy", variant = "outline", controlSize = "sm", selected = editField == "head" and editHead == 2, onClick = function() copyNote({ body = n.body, title = displayTitle(n) }) end }),
      ui.button({ glyph = "trash", text = "Delete", variant = "outline", controlSize = "sm", selected = editField == "head" and editHead == 3, onClick = deleteNote }),
    }),
    ui.row({ gap = 6, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, editorDots(n)),
  }
  table.insert(items, ui.row({ gap = 6, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
    ui.label({ text = "Title", color = "on_surface_variant", width = 40 }),
    ui.input({ key = "title" .. n.id .. editNonce, focus = editField == "title", value = n.name or "", placeholder = "default: first line", controlSize = "sm", flexGrow = 1, onChange = function(text)
      n.name = text
      saveNote(n)
    end, onSubmit = function()
      editField = "body"
      editNonce += 1
      render()
    end }),
  }))
  table.insert(items, ui.input({ key = "body" .. n.id .. editNonce, value = n.body, placeholder = "Write a note", multiline = true, focus = editField == "body", flexGrow = 1, onChange = function(text)
      n.body = text
      saveNote(n)
    end }))
  return ui.column({ gap = 8, flexGrow = 1 }, items)
end

local function countSelected()
  local count = 0
  for _ in pairs(selected) do
    count += 1
  end
  return count
end

local function deleteSelected()
  for id in pairs(selected) do
    removeNote(id)
  end
  selected = {}
  confirming = false
  selecting = false
  recolor = false
  if zone == "sel" then
    zone = "list"
  end
  cursorId = nil
  loadNotes()
  render()
end

-- One function per select-bar button, in button order; the mouse and alt+enter share them.
local function selectActions()
  local function reorder(where)
    return function()
      if countSelected() > 0 and not isFiltered() then
        moveNotes(selected, where)
      end
    end
  end
  return {
    function()
      for _, n in ipairs(notes) do
        if visible(n) then
          selected[n.id] = true
        end
      end
      confirming = false
      render()
    end,
    function()
      selected = {}
      confirming = false
      render()
    end,
    reorder("top"),
    reorder("up"),
    reorder("down"),
    reorder("bottom"),
    function()
      if countSelected() == 0 then
        return
      end
      if confirming then
        deleteSelected()
      else
        confirming = true
        render()
      end
    end,
  }
end

local function applyColor(name)
  for _, n in ipairs(notes) do
    if selected[n.id] then
      n.color = name
      saveNote(n)
    end
  end
  if name then
    lastColor = name
  end
  render()
end

recolorPick = function(name)
  if countSelected() > 0 then
    applyColor(name)
  end
end

local function recolorBar()
  local cells = {
    ui.button({ text = "All", variant = "ghost", controlSize = "sm", onClick = function()
      for _, n in ipairs(notes) do
        if visible(n) then
          selected[n.id] = true
        end
      end
      render()
    end }),
    ui.button({ text = "None", variant = "ghost", controlSize = "sm", onClick = function()
      selected = {}
      render()
    end }),
  }
  local any = countSelected() > 0
  table.insert(cells, ui.spacer({ flexGrow = 1 }))
  table.insert(cells, ui.button({ glyph = "x", variant = "ghost", controlSize = "sm", enabled = any, tooltip = "Remove the colour of the selected notes", onClick = function() applyColor(nil) end }))
  return ui.row({ gap = 3, align = "center" }, cells)
end

local function selectBar(compact)
  if recolor then
    return recolorBar()
  end
  local count = countSelected()
  local act = selectActions()
  local function on(i) return zone == "sel" and selCursor == i end
  local movable = count > 0 and not isFiltered()
  return ui.row({ gap = compact and 0 or 6, align = "center" }, {
    ui.button({ text = "All", variant = "ghost", controlSize = "sm", selected = on(1), onClick = act[1] }),
    ui.button({ text = "None", variant = "ghost", controlSize = "sm", selected = on(2), onClick = act[2] }),
    ui.spacer({ flexGrow = 1 }),
    ui.button({ glyph = "arrow-bar-up", variant = "ghost", controlSize = "sm", tooltip = "Move to top", enabled = movable, selected = on(3), onClick = act[3] }),
    ui.button({ glyph = "arrow-up", variant = "ghost", controlSize = "sm", tooltip = "Move up", enabled = movable, selected = on(4), onClick = act[4] }),
    ui.button({ glyph = "arrow-down", variant = "ghost", controlSize = "sm", tooltip = "Move down", enabled = movable, selected = on(5), onClick = act[5] }),
    ui.button({ glyph = "arrow-bar-down", variant = "ghost", controlSize = "sm", tooltip = "Move to bottom", enabled = movable, selected = on(6), onClick = act[6] }),
  })
end

-- File times of all notes; the two windows notice each other's writes by comparing them.
local function snapshot()
  local map = {}
  for _, name in ipairs(noctalia.listDir(NOTES) or {}) do
    local info = noctalia.fileInfo(NOTES .. "/" .. name)
    map[NOTES .. "/" .. name] = info and info.mtime or 0
  end
  return map
end

local function sameSnapshot(a, b)
  for k, v in pairs(a) do
    if b[k] ~= v then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local function toggleSelect()
  if current then
    -- Select while a note is open: back to the list, in select mode.
    finishEdit()
    selecting = true
    zone = "list"
  else
    selecting = not selecting
  end
  selCursor = 1
  if not selecting then
    recolor = false
  end
  if not selecting and zone == "sel" then
    zone = "list"
  end
  resetControl()
  selected = {}
  confirming = false
  render()
end

local function pinWindow()
  finishEdit()
  panel.close()
  pinSide.toggle("notes")
end

-- The three tool buttons; the mouse and the side zone of the keyboard share them.
local function binClick()
  if current then
    finishEdit()
  end
  if selecting and recolor then
    recolor = false
    confirming = false
    render()
  else
    toggleSelect()
  end
end

local function paletteClick()
  if current then
    finishEdit()
  end
  if selecting and recolor then
    toggleSelect()
  else
    if not selecting then
      toggleSelect()
    end
    recolor = true
    confirming = false
    render()
  end
end

local function moveClick()
  moving = not moving
  resetControl()
  render()
end

local function toolRow(on)
  on = on or function() return false end
  local items = {
    ui.button({ key = "pbin", glyph = "trash", variant = selecting and not recolor and "primary" or "outline", controlSize = "sm", selected = on(3), tooltip = "Select notes to delete or move", onClick = binClick }),
    ui.button({ key = "pcolor", glyph = "palette", variant = selecting and recolor and "primary" or "outline", controlSize = "sm", selected = on(4), tooltip = "Select notes and give them a colour", onClick = paletteClick }),
    ui.button({ key = "pmove", glyph = "arrows-up-down", variant = moving and "primary" or "outline", controlSize = "sm", selected = on(5), enabled = not selecting and not isFiltered(), tooltip = "Arrows on every note", onClick = moveClick }),
  }
  local delBtn = nil
  if selecting and not recolor then
    local count = countSelected()
    table.insert(items, ui.spacer({ flexGrow = 1 }))
    delBtn = ui.button({
      key = "pdel",
      glyph = "trash",
      text = confirming and `Sure? {count}` or `{count}`,
      variant = "destructive",
      controlSize = "sm",
      enabled = count > 0,
      selected = zone == "sel" and selCursor == 7,
      tooltip = "Delete the selected notes",
      onClick = selectActions()[7],
    })
    if pinned then
      table.insert(items, delBtn)
      delBtn = nil
    end
  end
  local row = ui.row({ gap = 6, align = "center", flexGrow = pinned and 1 or nil }, items)
  -- The 160 px sidebar has no room for the delete button beside the three icons.
  if delBtn then
    return ui.column({ gap = 6 }, { row, delBtn })
  end
  return row
end

render = function()
  if pinned then
    local children = {
      ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
        logo(),
        ui.label({ text = "Notes" }),
        ui.label({ text = hotkey("noctabox pinned notes"), color = "outline_variant", flexGrow = 1 }),
        ui.button({ glyph = "x", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 6, tooltip = "Close", onClick = function() pinSide.close("notes", pinned) end }),
      }),
      ui.row({ gap = 6, align = "center" }, {
        ui.spacer({ flexGrow = 1 }),
        ui.button({ glyph = "plus", text = "New", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 1, tooltip = "New note in the notes window", onClick = function() openMain("new") end }),
        ui.button({ glyph = "notes", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 2, tooltip = "Open the notes window", onClick = function() openMain() end }),
        ui.button({ glyph = "sticker", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 3, tooltip = "show/hide postits " .. hotkey("noctabox postits --front"), onClick = togglePostits }),
        ui.button({ glyph = "refresh", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 4, tooltip = "Reload", onClick = reload }),
        pinSide.dockButton("notes", pinned, render),
        ui.button({ glyph = "arrows-left-right", variant = "outline", controlSize = "sm", selected = zone == "top" and topCursor == 5, tooltip = "Move to the other side", onClick = function() pinSide.swap("notes", pinned) end }),
      }),
    }
    local block = {}
    local bar = colorBar()
    if bar then
      table.insert(block, bar)
    end
    if selecting then
      table.insert(block, selectBar(true))
    end
    if #block > 0 then
      table.insert(children, ui.column({ gap = 8, flexGrow = 0, fill = "surface_variant", radius = 10, padding = 6, border = "primary", borderWidth = 1 }, block))
    end
    table.insert(children, ui.scroll({ gap = 0, flexGrow = 1, key = "list", revealKey = cursorId and ("n" .. cursorId) or nil }, noteRows()))
    table.insert(children, ui.row({ fill = "surface", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, { toolRow() }))
    pinSide.render(pinned, ui.column({ gap = 8, padding = 10, flexGrow = 1 }, children))
    return
  end

  local function onSide(i) return zone == "side" and sideCursor == i end
  local side = {}
  table.insert(side, ui.button({ text = "New note", glyph = "plus", variant = "ghost", contentAlign = "start", selected = onSide(1), onClick = createNote }))
  table.insert(side, ui.button({ text = openMode == "editor" and "Open: editor" or "Open: list", glyph = openMode == "editor" and "pencil" or "list", variant = "ghost", contentAlign = "start", selected = onSide(2), tooltip = "Click on a note: edit it or show its text in the list", onClick = toggleMode }))

  local right
  if current then
    right = { editor() }
  else
    right = { searchBox() }
    local block = {}
    local bar = colorBar()
    if bar then
      table.insert(block, bar)
    end
    if selecting then
      table.insert(block, selectBar())
    end
    if #block > 0 then
      table.insert(right, ui.column({ gap = 8, flexGrow = 0, fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, block))
    end
    table.insert(right, ui.scroll({ gap = 0, flexGrow = 1, key = "list", revealKey = cursorId and ("n" .. cursorId) or nil }, noteRows()))
  end

  panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 10, padding = 12, height = 552 }, {
    ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, {
      logo(),
      ui.label({ text = "Notes" }),
      ui.label({ text = hotkey("noctabox/notes:main"), color = "outline_variant", flexGrow = 1 }),
      ui.button({ key = "postits", glyph = "sticker", variant = "outline", controlSize = "sm", tooltip = "show/hide postits " .. hotkey("noctabox postits --front"), onClick = togglePostits }),
      ui.button({ key = "reload", glyph = "refresh", variant = "outline", controlSize = "sm", tooltip = "Re-read notes from disk", onClick = reload }),
      ui.button({ key = "pin", glyph = "pin", variant = "outline", controlSize = "sm", tooltip = "Pin window", onClick = pinWindow }),
      ui.button({ key = "close", glyph = "x", variant = "outline", controlSize = "sm", tooltip = "Close", onClick = function() panel.close() end }),
    }),
    ui.row({ gap = 12, flexGrow = 1 }, {
      ui.column({ gap = 4, width = 160, fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, { ui.column({ gap = 4, flexGrow = 1 }, side), toolRow(onSide) }),
      ui.column({ gap = 8, flexGrow = 1 }, right),
    }),
  }))
end

local ticks = 0

local function open(context)
  NOTES = root()
  local mode = modePath() and noctalia.readFile(modePath())
  openMode = mode and string.match(mode, "^list") and "list" or "editor"
  if not NOTES then
    noctalia.notify("Notes", "No plugin data directory")
    return
  end
  query = ""
  searchNonce += 1
  focusSearch = false
  current = nil
  selecting = false
  recolor = false
  moving = false
  selected = {}
  confirming = false
  colorFilter = {}
  cursorId = nil
  dotCursor = 0
  resetControl()
  zone = "list"
  reload()
  lastSnapshot = snapshot()
  if context == "new" and not pinned and openMode == "editor" then
    createNote()
  elseif context and string.sub(context, 1, 5) == "edit:" and not pinned then
    local id = string.sub(context, 6)
    for _, n in ipairs(notes) do
      if n.id == id then
        current = n
        render()
        break
      end
    end
  end
end

local function tick()
  ticks += 1
  -- An open editor is not redrawn under the user; Back reloads the list.
  if NOTES and not current and ticks % 2 == 0 then
    local snap = snapshot()
    if not sameSnapshot(snap, lastSnapshot) then
      lastSnapshot = snap
      reload()
    end
  end
end

-- Alt chords only: plain arrows and letters belong to the text boxes.
local function onKey(chord)
  if chord == "alt+q" then
    panel.close()
    return
  end
  if chord == "escape" and not current then
    panel.close()
    return
  end
  if current then
    if chord == "escape" then
      finishEdit()
      render()
      return
    end
    local digit = string.match(chord, "^alt%+(%d)$")
    if digit then
      local c = COLORS[tonumber(digit)]
      if c then
        setColor(current, c.name)
      elseif digit == "0" and current.color then
        setColor(current, current.color)
      end
      return
    end
    local rows = { "head", "colors", "title", "body" }
    local at = #rows
    for i, r in ipairs(rows) do
      if r == editField then
        at = i
      end
    end
    if chord == "alt+s" then
      editField = editField == "body" and "title" or "body"
      editNonce += 1
    elseif chord == "alt+up" or chord == "alt+down" then
      local to = rows[math.max(1, math.min(#rows, at + (chord == "alt+down" and 1 or -1)))]
      if to == editField then
        return
      end
      editField = to
      if to == "colors" then
        -- Start on the note's color, else the one used last.
        local want = current.color or lastColor
        colorIdx = 1
        for i, c in ipairs(COLORS) do
          if c.name == want then
            colorIdx = i
          end
        end
      end
      -- A new input key drops the focus, which stops the text cursor blinking.
      editNonce += 1
    elseif (chord == "alt+left" or chord == "alt+right") and editField == "colors" then
      colorIdx = math.max(1, math.min(#COLORS, colorIdx + (chord == "alt+right" and 1 or -1)))
    elseif chord == "alt+enter" and editField == "colors" then
      setColor(current, COLORS[colorIdx].name)
      return
    elseif (chord == "alt+left" or chord == "alt+right") and editField == "head" then
      editHead = (editHead - 1 + (chord == "alt+right" and 1 or -1)) % 3 + 1
    elseif chord == "alt+enter" and editField == "head" then
      if editHead == 1 then
        finishEdit()
      elseif editHead == 2 then
        copyNote({ body = current.body, title = displayTitle(current) })
        return
      else
        deleteNote()
        return
      end
    else
      return
    end
    render()
    return
  end
  local list = {}
  for _, n in ipairs(notes) do
    if visible(n) then
      table.insert(list, n)
    end
  end
  local dots = recolor and #COLORS or #dotColors()
  local cursorNote
  for _, n in ipairs(list) do
    if n.id == cursorId then
      cursorNote = n
    end
  end
  local step = (chord == "alt+down" or chord == "alt+right") and 1 or -1
  if chord == "alt+up" or chord == "alt+down" then
    local idx = 0
    for i, n in ipairs(list) do
      if n.id == cursorId then
        idx = i
      end
    end
    local acts = {}
    if zone == "list" and idx > 0 then
      local _, a = noteControls(list[idx])
      acts = a
    end
    if zone == "side" then
      sideCursor = math.max(1, math.min(5, sideCursor + step))
    elseif #acts > 0 and ((step == 1 and itemRow == 1) or (step == -1 and itemRow == 2)) then
      if step == 1 then
        itemRow = 2
        itemIdx = 1
      else
        resetControl()
      end
    elseif zone == "list" and (step == 1 or idx > 1) then
      resetControl()
      idx = idx == 0 and (step == 1 and 1 or #list) or math.max(1, math.min(#list, idx + step))
      cursorId = list[idx] and list[idx].id or nil
    elseif step == -1 then
      if zone == "list" and selecting and not pinned then
        zone = "sel"
      elseif (zone == "list" or zone == "sel") and dots > 0 then
        zone = "dots"
        dotCursor = math.max(1, math.min(dots, dotCursor))
      elseif pinned then
        zone = "top"
      end
    elseif zone == "top" then
      zone = dots > 0 and "dots" or "list"
      if zone == "list" then
        cursorId = cursorId or (list[1] and list[1].id)
      end
    elseif zone == "dots" and selecting and not pinned then
      zone = "sel"
    elseif zone == "dots" or zone == "sel" then
      zone = "list"
      cursorId = cursorId or (list[1] and list[1].id)
    end
  elseif chord == "alt+left" or chord == "alt+right" then
    if zone == "sel" then
      selCursor = math.max(1, math.min(7, selCursor + step))
    elseif zone == "top" then
      topCursor = (topCursor - 1 + step) % 6 + 1
    elseif zone == "side" then
      if step == -1 then
        return
      end
      zone = "list"
      cursorId = cursorId or (list[1] and list[1].id)
    elseif zone == "list" and cursorNote then
      local head, acts = noteControls(cursorNote)
      local row = itemRow == 2 and #acts > 0 and acts or head
      local to = math.max(1, math.min(#row, itemIdx)) + step
      if to >= 1 and to <= #row then
        itemIdx = to
      elseif step == -1 and itemRow == 1 and not pinned then
        zone = "side"
      else
        return
      end
    elseif not pinned and (zone == "list" or (zone == "dots" and step == -1 and dotCursor <= 1)) then
      if step == 1 then
        return
      end
      zone = "side"
    elseif dots > 0 then
      zone = "dots"
      if dotCursor < 1 or dotCursor > dots then
        dotCursor = step == 1 and 1 or dots
      else
        dotCursor = (dotCursor - 1 + step) % dots + 1
      end
    else
      return
    end
  elseif chord == "alt+s" then
    if pinned then
      return
    end
    searchNonce += 1
    focusSearch = true
  elseif chord == "alt+enter" then
    if zone == "top" then
      local actions = { function() openMain("new") end, function() openMain() end, togglePostits, reload, function() pinSide.swap("notes", pinned) end, function() panel.close() end }
      actions[topCursor]()
      return
    elseif zone == "side" then
      local actions = { createNote, toggleMode, binClick, paletteClick, moveClick }
      actions[sideCursor]()
      return
    elseif zone == "sel" then
      if recolor and selCursor > 2 then
        return
      end
      selectActions()[selCursor]()
      return
    elseif zone == "dots" then
      local c = (recolor and COLORS or dotColors())[dotCursor]
      if c then
        if recolor then
          recolorPick(c.name)
        else
          toggleColor(c.name)
        end
      end
      return
    end
    if cursorNote then
      local ctl = currentControl(cursorNote)
      if ctl == "select" then
        toggleChecked(cursorNote)
      elseif ctl == "copy" then
        copyNote(cursorNote)
      elseif ctl == "up" or ctl == "down" then
        moveNotes({ [cursorNote.id] = true }, ctl)
      else
        toggleOpen(cursorNote)
      end
    end
    return
  elseif chord == "alt+c" or chord == "alt+e" then
    for _, n in ipairs(list) do
      if zone == "list" and n.id == cursorId then
        if chord == "alt+c" then
          copyNote(n)
        elseif not pinned then
          current = n
        end
      end
    end
  else
    return
  end
  render()
end

return open, tick, finishEdit, onKey
end
