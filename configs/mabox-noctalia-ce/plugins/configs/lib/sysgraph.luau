--!nonstrict
-- Sys-info-graph options that Noctalia's widget window cannot offer: a font chooser and the parts in columns.
local M = {}

-- Each group lists its rows of chips.
local GROUPS = {
  { "System", { { { "system", "System" }, { "packages", "Packages" } }, { { "time", "Time" }, { "media", "Media" } } } },
  { "Hardware", { { { "processor", "Processor" }, { "gpu", "GPU" } }, { { "memory", "Memory" }, { "processes", "Processes" } } } },
  { "Network & disks", { { { "network", "Network" }, { "diskio", "Disk I/O" } }, { { "filesystem", "Filesystem" } } } },
}
local THREADS = { "threads", "CPU threads" }
-- The parts of the card, in drawing order.
local COLUMN = {
  { "info", "Information" }, { "processor", "Processor" }, { "gpu", "GPU" }, { "memory", "Memory" }, { "processes", "Processes" },
  { "network", "Network" }, { "diskio", "Disk I/O" }, { "filesystem", "Filesystem" }, { "media", "Media" }, { "custom", "Custom" },
}
local RIGHT = "network diskio filesystem custom"

local MAX_COMMANDS = 8

local open = false
local note = nil
-- The command being added or edited, and the one waiting for a delete confirm.
local form, deleting, generation = nil, nil, 0
local commandRows
local resizing = false
-- Values just written, until the state file has them.
local pending = {}
-- The font name on screen: the dialog runs detached, so the panel has to watch for the new one.
local shownId, shownFont = nil, nil

local SET_CMD = 'k=$1; v=$2; shift 2; rc=0; for id in "$@"; do noctalia msg config-set "desktop_widgets.widget.$id.settings.$k" "$v" >/dev/null || rc=1; done; exit $rc'

-- Runs detached: the panel closes for the dialog.
local FONT_CMD = [[
font=$1; shift
if [ "$font" = pick ]; then
  out=$(yad --font --separate-output --title="Sys-info-graph font") || exit 0
  font=$(printf '%s' "${out%%|*}" | tr -d '"\\')
fi
for id in "$@"; do noctalia msg config-set "desktop_widgets.widget.$id.settings.font" "\"$font\""; done
]]

local function unquote(value)
  return string.match(value or "", "^['\"](.*)['\"]$") or ""
end

local function current(kind, key, saved)
  if pending[key] == saved then
    pending[key] = nil
  end
  if pending[key] ~= nil then
    return pending[key]
  end
  return saved
end

local function write(kind, key, value, toml, render)
  pending[key] = value
  noctalia.runAsync({ "sh", "-c", SET_CMD, "sh", key, toml, table.unpack(kind.ids) }, function(r)
    note = nil
    if r.exitCode ~= nil and r.exitCode ~= 0 then
      pending[key] = nil
      note = "Could not change the setting"
    end
    render()
  end)
  render()
end

-- Filled is on, outlined is off. The state is in the key: a reused button keeps its old border.
local function chip(key, title, on, onClick, tooltip)
  return ui.button({ key = "sg-c-" .. key .. (on and "1" or "0"), text = title, variant = on and "primary" or "outline", controlSize = "sm", flexGrow = 1, tooltip = tooltip, onClick = onClick })
end

local function words(set)
  local list = {}
  for word in pairs(set) do
    table.insert(list, word)
  end
  table.sort(list)
  return table.concat(list, " ")
end

local function partSwitch(kind, hidden, part, render)
  local key, title = part[1], part[2]
  return chip(key, title, not hidden[key], function()
    hidden[key] = (not hidden[key]) or nil
    local list = words(hidden)
    write(kind, "hide", list, '"' .. list .. '"', render)
  end)
end

local function heading(text)
  return ui.label({ text = text, color = "primary", fontSize = 12, fontWeight = "bold" })
end

local function fontRow(kind, pinned)
  local current = unquote(kind.settings.font)
  shownId, shownFont = kind.ids[1], kind.settings.font
  local function run(font)
    if not pinned and font == "pick" then
      panel.close()
    end
    noctalia.runAsync({ "setsid", "-f", "sh", "-c", FONT_CMD, "sh", font, table.unpack(kind.ids) })
  end
  return ui.row({ key = "sg-font", gap = 6, align = "center" }, {
    ui.label({ text = "Font: " .. (current ~= "" and current or "shell font"), flexGrow = 1, color = "on_surface", maxLines = 1 }),
    ui.button({ key = "sg-font-pick", glyph = "typography", text = "Choose", variant = "outline", controlSize = "sm", onClick = function() run("pick") end }),
    ui.button({ key = "sg-font-reset", glyph = "restore", variant = "ghost", controlSize = "sm", tooltip = "Back to the shell font", onClick = function() run("") end }),
  })
end

-- A resized widget scales its content into the saved box, so the box has to widen with the card
-- or the text shrinks. The edge nearest the screen side stays where it is.
local COLUMNS_CMD = [[
rc=0; v=$1; shift
while [ $# -ge 3 ]; do
  p="desktop_widgets.widget.$1"
  noctalia msg config-set "$p.settings.two_columns" "$v" >/dev/null || rc=1
  if [ "$2" != - ]; then
    noctalia msg config-set "$p.box_width" "$2" >/dev/null || rc=1
    noctalia msg config-set "$p.cx" "$3" >/dev/null || rc=1
  fi
  shift 3
done
exit $rc
]]

local function setColumns(kind, two, render)
  -- a second click would resize from the box the first has not saved yet
  if resizing then
    return
  end
  resizing = true
  local args = {}
  for _, w in ipairs(kind.placed) do
    local card = math.max(260, math.min(700, tonumber(w.settings.width) or 360))
    -- 2 * (card - 20) + 16 gutter + 20 padding, as the widget draws it
    local ratio = (2 * card - 4) / card
    local box, cx = "-", "-"
    local was = w.settings.two_columns == "true"
    if was ~= two and (w.box_width or 0) > 0 and w.cx and (w.placement_width or 0) > 0 then
      local new = two and w.box_width * ratio or w.box_width / ratio
      local half = (new - w.box_width) / 2
      local x = w.cx > w.placement_width / 2 and w.cx - half or w.cx + half
      x = math.max(new / 2, math.min(w.placement_width - new / 2, x))
      box, cx = string.format("%.1f", new), string.format("%.1f", x)
    end
    table.insert(args, w.id)
    table.insert(args, box)
    table.insert(args, cx)
  end
  pending.two_columns = two
  noctalia.runAsync({ "sh", "-c", COLUMNS_CMD, "sh", tostring(two), table.unpack(args) }, function(r)
    resizing = false
    note = nil
    if r.exitCode ~= nil and r.exitCode ~= 0 then
      pending.two_columns = nil
      note = "Could not change the setting"
    end
    render()
  end)
  render()
end

local function layoutRows(kind, card, render)
  local two = current(kind, "two_columns", kind.settings.two_columns == "true")
  table.insert(card, ui.row({ key = "sg-cols", gap = 6 }, {
    chip("two", "2 columns", two, function()
      setColumns(kind, not two, render)
    end, "Draw the card in two columns"),
  }))
  if not two then
    return
  end
  local saved = kind.settings.right and unquote(kind.settings.right) or RIGHT
  local right = {}
  for word in string.gmatch(current(kind, "right", saved), "%a+") do
    right[word] = true
  end
  -- Two lists, a click moves a part across: an on/off chip read as showing or hiding the part.
  for side, title in ipairs({ "Left column", "Right column" }) do
    table.insert(card, ui.label({ key = "sg-side" .. side, text = title, color = "on_surface_variant", fontSize = 11 }))
    local chips = {}
    for _, part in ipairs(COLUMN) do
      local key = part[1]
      if (right[key] == true) == (side == 2) then
        table.insert(chips, ui.button({ key = "sg-move-" .. key .. side, text = part[2], glyph = side == 1 and "arrow-down" or "arrow-up", variant = "outline", controlSize = "sm", flexGrow = 1, tooltip = side == 1 and "Move to the right column" or "Move to the left column", onClick = function()
          right[key] = (not right[key]) or nil
          local list = words(right)
          write(kind, "right", list, '"' .. list .. '"', render)
        end }))
      end
    end
    if #chips == 0 then
      table.insert(card, ui.label({ key = "sg-none" .. side, text = "none", color = "on_surface_variant", fontSize = 11 }))
    end
    for i = 1, #chips, 2 do
      table.insert(card, ui.row({ key = "sg-side" .. side .. "r" .. i, gap = 6 }, { table.unpack(chips, i, math.min(i + 1, #chips)) }))
    end
  end
end

-- True once when the saved font differs from the shown one.
function M.changed()
  if deleting and os.time() - deleting.at >= 5 then
    deleting = nil
    return true
  end
  if not open or not shownId then
    return false
  end
  local base = noctalia.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = (noctalia.getenv("HOME") or "") .. "/.local/state"
  end
  local text = noctalia.readFile(base .. "/noctalia/settings.toml") or ""
  local _, from = string.find(text, "[desktop_widgets.widget." .. shownId .. ".settings]", 1, true)
  if not from then
    return false
  end
  local to = string.find(text, "\n%s*%[", from) or #text
  local font = string.match(string.sub(text, from, to), "\n%s*font%s*=%s*([^\n]-)%s*\n")
  if font == shownFont then
    return false
  end
  shownFont = font
  return true
end

local function commandsFile()
  local base = noctalia.getenv("XDG_CONFIG_HOME")
  if not base or base == "" then
    base = (noctalia.getenv("HOME") or "") .. "/.config"
  end
  return base .. "/mabox-noctalia-ce/sys-info-graph.commands"
end

local function readCommands()
  local out = {}
  for line in string.gmatch(noctalia.readFile(commandsFile()) or "", "[^\n]+") do
    local every, title, command = string.match(line, "^(%d+)\t([^\t]*)\t(.+)$")
    if command then
      table.insert(out, { every = every, title = title, command = command })
    end
  end
  return out
end

local function saveCommands(list)
  local out = {}
  for _, c in ipairs(list) do
    table.insert(out, c.every .. "\t" .. c.title .. "\t" .. c.command .. "\n")
  end
  if not noctalia.writeFile(commandsFile(), table.concat(out)) then
    note = "Could not save the command"
    return false
  end
  return true
end

local function oneLine(text)
  return (string.gsub(string.gsub(text, "[\t\r\n]", " "), "^%s*(.-)%s*$", "%1"))
end

local function saveForm(render)
  local title, command = oneLine(form.title), oneLine(form.command)
  if title == "" or command == "" then
    note = "A title and a command are needed"
    return render()
  end
  local every = math.max(2, math.min(86400, math.floor(tonumber(form.every) or 10)))
  local list = readCommands()
  list[form.index or #list + 1] = { every = tostring(every), title = title, command = command }
  note = nil
  if saveCommands(list) then
    form = nil
  end
  render()
end

local function openForm(index, c)
  generation += 1
  form = { index = index, title = c and c.title or "", command = c and c.command or "", every = c and c.every or "10" }
  deleting, note = nil, nil
end

local function formRows(card, render)
  local function field(key, name, placeholder)
    table.insert(card, ui.label({ key = "sg-l-" .. key, text = name, color = "on_surface_variant", fontSize = 11 }))
    table.insert(card, ui.input({ key = "sg-i-" .. key .. generation, value = form[key], placeholder = placeholder, controlSize = "sm", frameVisible = true,
      onChange = function(t) form[key] = t end, onSubmit = function(t) form[key] = t; saveForm(render) end }))
  end
  field("title", "Title", "Failed services")
  field("command", "Command", "systemctl --failed --no-legend | wc -l")
  field("every", "Seconds between runs", "10")
  table.insert(card, ui.row({ key = "sg-form", gap = 6 }, {
    ui.button({ key = "sg-save", text = "Save", variant = "primary", controlSize = "sm", onClick = function() saveForm(render) end }),
    ui.button({ key = "sg-cancel", text = "Cancel", variant = "ghost", controlSize = "sm", onClick = function()
      form, note = nil, nil
      render()
    end }),
  }))
end

-- Delete asks twice; the question lapses after 5 s.
commandRows = function(card, render)
  local list = readCommands()
  if deleting and os.time() - deleting.at >= 5 then
    deleting = nil
  end
  for i, c in ipairs(list) do
    local confirm = deleting ~= nil and deleting.index == i
    local cells = { ui.label({ text = c.title, color = "on_surface", flexGrow = 1, maxLines = 1 }) }
    if confirm then
      table.insert(cells, ui.button({ key = "sg-yes" .. i, text = "Delete", variant = "destructive", controlSize = "sm", onClick = function()
        table.remove(list, i)
        deleting, form = nil, nil
        saveCommands(list)
        render()
      end }))
      table.insert(cells, ui.button({ key = "sg-no" .. i, text = "Cancel", variant = "ghost", controlSize = "sm", onClick = function()
        deleting = nil
        render()
      end }))
    else
      table.insert(cells, ui.button({ key = "sg-edit" .. i, glyph = "pencil", variant = "outline", controlSize = "sm", tooltip = c.command, onClick = function()
        openForm(i, c)
        render()
      end }))
      table.insert(cells, ui.button({ key = "sg-del" .. i, glyph = "trash", variant = "outline", controlSize = "sm", tooltip = "Delete", onClick = function()
        deleting, form = { index = i, at = os.time() }, nil
        render()
      end }))
    end
    table.insert(card, ui.row({ key = "sg-cmd" .. i .. (confirm and "c" or ""), gap = 6, align = "center" }, cells))
  end
  if form then
    formRows(card, render)
  elseif #list < MAX_COMMANDS then
    table.insert(card, ui.button({ key = "sg-add", glyph = "plus", text = "Add command", variant = "outline", controlSize = "sm", onClick = function()
      openForm(nil, nil)
      render()
    end }))
  end
end

function M.rows(kind, render, pinned)
  local rows = { ui.button({ key = "sg-fold", text = "Sys-info-graph", glyph = open and "chevron-down" or "chevron-right", variant = "outline", controlSize = "sm", contentAlign = "start", tooltip = "Font, parts and views of the widget", onClick = function()
    open = not open
    render()
  end }) }
  if not open then
    return rows
  end
  local hidden = {}
  for word in string.gmatch(current(kind, "hide", unquote(kind.settings.hide)), "%a+") do
    hidden[word] = true
  end
  local private = current(kind, "private", kind.settings.private == "true")
  local card = { fontRow(kind, pinned), ui.separator({ color = "outline_variant" }) }
  for _, group in ipairs(GROUPS) do
    table.insert(card, heading(group[1]))
    for i, parts in ipairs(group[2]) do
      local chips = {}
      for _, part in ipairs(parts) do
        table.insert(chips, partSwitch(kind, hidden, part, render))
      end
      table.insert(card, ui.row({ key = "sg-r-" .. group[1] .. i, gap = 6 }, chips))
    end
  end
  table.insert(card, ui.separator({ color = "outline_variant" }))
  table.insert(card, heading("Layout"))
  layoutRows(kind, card, render)
  table.insert(card, ui.separator({ color = "outline_variant" }))
  table.insert(card, heading("Custom commands"))
  table.insert(card, ui.row({ key = "sg-custom", gap = 6 }, { partSwitch(kind, hidden, { "custom", "Custom" }, render) }))
  commandRows(card, render)
  table.insert(card, ui.separator({ color = "outline_variant" }))
  table.insert(card, heading("View"))
  table.insert(card, ui.row({ key = "sg-view", gap = 6 }, {
    partSwitch(kind, hidden, THREADS, render),
    chip("private", "Private info", private, function()
      write(kind, "private", not private, tostring(not private), render)
    end, "Show IP, MAC and DNS addresses in the Network part"),
  }))
  local all = current(kind, "disks", unquote(kind.settings.disks)) == "all"
  -- it only changes Disk I/O, so it is gone while that part is off
  if not hidden.diskio then
    table.insert(card, ui.row({ key = "sg-view2", gap = 6 }, {
      chip("alldisks", "Disk I/O: all disks", all, function()
        write(kind, "disks", all and "" or "all", all and '""' or '"all"', render)
      end, "Every mounted disk instead of only the system disk"),
    }))
  end
  if note then
    table.insert(card, ui.label({ text = note, color = "error", fontSize = 12 }))
  end
  table.insert(rows, ui.column({ key = "sg-card", gap = 8, padding = 10, radius = 8, border = "outline_variant", borderWidth = 1 }, card))
  return rows
end

return M
