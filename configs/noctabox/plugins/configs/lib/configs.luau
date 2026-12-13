--!nonstrict
-- Configs: list of config files from paths.luau plus the user's config-paths.local.
local DEFAULT = require("./paths.luau")

local pinSide = require("./side.luau")
local kbd = require("./kbd.luau")
local logo = require("./celogo.luau")
local hotkey = require("./hotkey.luau")
local lockscreen = require("./lockscreen.luau")
local uiscale = require("./uiscale.luau")
local solidpanels = require("./solidpanels.luau")
local postits = require("./postits.luau")
local tiling = require("./tiling.luau")
local greeter = require("./greeter.luau")
local widgetradius = require("./widgetradius.luau")
local toml = require("./tomlsection.luau")
local solid = require("./solid.luau")

return function(pinned)
-- Prints group|name|path|state for every entry whose command (or path) exists.
local PROBE = [[
printf '%s\n' "$1" | while IFS='|' read -r g n c p x; do
  [ -n "$p" ] || continue
  case $p in "~"*) p=$HOME${p#"~"} ;; esac
  if [ "$c" = "-" ]; then [ -e "$p" ] || continue
  else command -v "$c" >/dev/null || continue; fi
  if [ -e "$p" ]; then s=ok; else s=missing; fi
  printf '%s|%s|%s|%s|%s\n' "$g" "$n" "$p" "$s" "$x"
done
]]

local OPEN = [[
if [ -d "$1" ]; then exec noctabox files "$1"; fi
if command -v geany >/dev/null; then exec geany "$1"; fi
exec xdg-open "$1"
]]

-- A directory opens itself, a file opens its folder.
local SHOW = [[
if [ -d "$1" ]; then exec noctabox files "$1"; fi
exec noctabox files "$(dirname "$1")"
]]

-- Path of the file copied in the file manager (Ctrl+C or Copy Path): file:// uri or plain text.
local PASTE = [[
c=$(wl-paste -n -t text/uri-list 2>/dev/null | head -n1 | tr -d '\r')
[ -n "$c" ] || c=$(wl-paste -n 2>/dev/null | head -n1)
c=${c#file://}
printf '%b' "$(printf '%s' "$c" | sed 's/%\(..\)/\\x\1/g')"
]]

-- Plugins with a pinned window.
local widgets = {}
local switches = {}
local PINNED_PLUGINS = { { "colors", "Colors" }, { "notes", "Notes" }, { "status", "Status" }, { "configs", "Configs" }, { "places", "Places" }, { "crypto", "Crypto" } }

-- Ids of the plugins that declare a [[desktop_widget]] in their plugin.toml.
local WIDGET_IDS = [[
for d in $(noctalia msg plugins source list | awk '$2=="path"{print $3}'); do
  grep -l '^\[\[desktop_widget\]\]' "$d"/*/plugin.toml 2>/dev/null
done | xargs -r sed -s -n '1s/^id = "\(.*\)"/\1/p'
]]

-- Prints name<TAB>tooltip<TAB>left<TAB>middle<TAB>right<TAB>glyph for every custom_button widget that is in the bar, in bar order.
local BUTTONS = [[
used=$(for k in start center end; do noctalia msg config-get "bar.default.$k"; done | grep -o "'[^']*'" | tr -d "'" | tr '\n' '|')
noctalia msg config-get widget | awk -v used="|$used" '
function unq(v,   q) { q = substr(v, 1, 1); v = substr(v, 2, length(v) - 2); if (q == "\"") { gsub(/\\\\/, "\001", v); gsub(/\\"/, "\"", v); gsub(/\001/, "\\", v) } return v }
/^\[[^.]*\]$/ { cur = substr($0, 2, length($0) - 2); sec = "top"; names[++n] = cur; next }
/^ *\[.*\.actions\]$/ { sec = "act"; next }
/^ *\[/ { sec = "other"; next }
{
  l = $0; sub(/^ +/, "", l); i = index(l, " = ")
  if (!i) next
  k = substr(l, 1, i - 1); v = unq(substr(l, i + 3))
  if (sec == "top") { if (k == "type" && v == "custom_button") btn[cur] = 1; if (k == "tooltip") tip[cur] = v; if (k == "glyph") gly[cur] = v }
  else if (sec == "act") act[cur, k] = v
}
END { m = split(used, ord, "|"); for (j = 1; j <= m; j++) { c = ord[j]; if (c != "" && btn[c] && !seen[c]++) printf "%s\t%s\t%s\t%s\t%s\t%s\n", c, tip[c], act[c, "left"], act[c, "middle"], act[c, "right"], gly[c] } }
'
]]

-- Same columns as BUTTONS, read from the user's config.toml, else the packaged one.
local DEFAULTS = [[
f=${XDG_CONFIG_HOME:-$HOME/.config}/noctabox/noctalia/config.toml
[ -r "$f" ] || f=/usr/share/noctabox/noctalia/config.toml
[ -r "$f" ] && awk '
function unq(v,   q) { q = substr(v, 1, 1); v = substr(v, 2, length(v) - 2); if (q == "\"") { gsub(/\\\\/, "\001", v); gsub(/\\"/, "\"", v); gsub(/\001/, "\\", v) } return v }
/^\[widget\.[^.]*\]$/ { cur = substr($0, 9, length($0) - 9); sec = "top"; names[++n] = cur; next }
/^\[widget\.[^.]*\.actions\]$/ { sec = "act"; cur = substr($0, 9, length($0) - 17); next }
/^\[/ { sec = "other"; next }
{
  i = index($0, " = ")
  if (!i) next
  k = substr($0, 1, i - 1); v = unq(substr($0, i + 3))
  if (sec == "top") { if (k == "type" && v == "custom_button") btn[cur] = 1; if (k == "tooltip") tip[cur] = v; if (k == "glyph") gly[cur] = v }
  else if (sec == "act") act[cur, k] = v
}
END { for (j = 1; j <= n; j++) { c = names[j]; if (btn[c]) printf "%s\t%s\t%s\t%s\t%s\t%s\n", c, tip[c], act[c, "left"], act[c, "middle"], act[c, "right"], gly[c] } }
' "$f"
]]

-- $1 = widget, then key/value pairs (values already TOML-quoted); reload so the bar picks them up.
local SAVE = [[
n="$1"; shift
while [ $# -ge 2 ]; do
  noctalia msg config-set "widget.$n.$1" "$2" >/dev/null || exit 1
  shift 2
done
noctalia msg config-reload >/dev/null
]]

-- $1 = widget, then key/value pairs; also appends the widget to the end of the bar and reloads.
local ADD = [=[
n="$1"; shift
t=$(noctalia msg config-get "widget.$n.type" 2>/dev/null)
case "$t" in ""|"error: path not found"*|*custom_button*) ;; *) exit 3 ;; esac
while [ $# -ge 2 ]; do
  noctalia msg config-set "widget.$n.$1" "$2" >/dev/null || exit 1
  shift 2
done
all=$(for k in start center end; do noctalia msg config-get "bar.default.$k"; done)
case "$all" in
  *"'$n'"*) ;;
  *) list=$(noctalia msg config-get bar.default.end | tr -d '\n')
     new=$(printf '%s' "$list" | sed -E "s/^\[[[:space:]]*\]$/['$n']/;t;s/,?[[:space:]]*\][[:space:]]*$/, '$n']/")
     noctalia msg config-set bar.default.end "$new" >/dev/null || exit 1 ;;
esac
noctalia msg config-reload >/dev/null
]=]

-- $1 = widget; takes it out of the bar lists and reloads. The [widget.x] block stays.
local REMOVE = [=[
n="$1"
e=$(printf '%s' "$n" | sed 's/[][\.*^$\/+?(){}|]/\\&/g')
found=0
for k in start center end; do
  list=$(noctalia msg config-get "bar.default.$k" 2>/dev/null | tr -d '\n')
  case "$list" in
    *"'$n'"*)
      found=1
      new=$(printf '%s' "$list" | sed -E "s/'$e'[[:space:]]*,[[:space:]]*//;t;s/,[[:space:]]*'$e'[[:space:]]*//;t;s/'$e'//")
      noctalia msg config-set "bar.default.$k" "$new" >/dev/null || exit 1 ;;
  esac
done
[ "$found" = 1 ] || exit 4
noctalia msg config-reload >/dev/null
]=]

-- $1 = widget, $2 = up|down: moves the widget one place in the bar, past any widget (across bar sections too) and reloads.
local MOVE = [=[
n="$1"; dir="$2"
ls=$(noctalia msg config-get bar.default.start 2>/dev/null) && lc=$(noctalia msg config-get bar.default.center 2>/dev/null) && le=$(noctalia msg config-get bar.default.end 2>/dev/null) || exit 6
names() { printf '%s' "$2" | tr -d '\n' | grep -o "'[^']*'" | tr -d "'" | sed "s/^/$1 /"; }
out=$({ names start "$ls"; names center "$lc"; names end "$le"; } | awk -v n="$n" -v dir="$dir" -v q="'" '
{ sec[NR] = $1; nm[NR] = $2; if ($2 == n) me = NR }
END {
  if (!me) exit 4
  j = me + (dir == "up" ? -1 : 1)
  if (j < 1 || j > NR) exit 5
  t = nm[me]; nm[me] = nm[j]; nm[j] = t
  for (i = 1; i <= NR; i++) lst[sec[i]] = lst[sec[i]] (lst[sec[i]] == "" ? "" : ", ") q nm[i] q
  print sec[me], "[" lst[sec[me]] "]"
  if (sec[j] != sec[me]) print sec[j], "[" lst[sec[j]] "]"
}')
rc=$?
[ "$rc" = 0 ] || exit "$rc"
while read -r k v; do
  noctalia msg config-set "bar.default.$k" "$v" >/dev/null || exit 1
done <<EOF
$out
EOF
noctalia msg config-reload >/dev/null
]=]

local FIELDS = {
  { "glyph", "Icon (Tabler name, e.g. camera)", "glyph" },
  { "tooltip", "Tooltip", "tooltip" },
  { "left", "Left click", "actions.left" },
  { "middle", "Middle click", "actions.middle" },
  { "right", "Right click", "actions.right" },
}

-- Prints plugin-id:panel-id for every [[panel]] of every plugin, except the pinned windows.
local PANELS = [[
noctalia msg plugins source list | awk '$2=="path"{print $3}' | while IFS= read -r d; do
  for f in "$d"/*/plugin.toml; do
    [ -f "$f" ] && awk '
      /^id = / { v = $3; gsub(/"/, "", v); if (!pid) pid = v; else if (p) { if (v !~ /^pin/) print pid ":" v; p = 0 } }
      /^\[\[panel\]\]/ { p = 1 }
    ' "$f"
  done
done | awk '!seen[$0]++'
]]
local entries = {}
local buttons = {}
local defaults = {}
local prev = {}
local version = {}

-- The Add form starts empty; these show as grey examples.
local EXAMPLE = {
  name = "status",
  glyph = "activity",
  tooltip = "system status",
  left = "exec noctalia msg panel-toggle noctabox/status:main",
  middle = "none",
  right = "exec noctalia msg panel-toggle noctabox/status:pinned-left",
}
local newBtn = { name = "", glyph = "", tooltip = "", left = "", middle = "", right = "" }
local newBtnVersion = 0
local panels = {}
local staticLoaded = false
local hasFitts = false
local drafts = {}
local confirmRemove = {}
local barSort = false
local moving = false
local armCount = 0
local plugins = {}
local failed = {}
-- Plugins with a pinned window; keep in step with `plugins` in lib/scripts/pinned.
local PINNABLE = { colors = true, notes = true, status = true, configs = true, capture = true, places = true, crypto = true }
local stopped = {}
local expanded = {}
local newName = ""
local newNote = ""
local noteNonce = 0
local editUid, editText = nil, ""
local newPath = ""
local render
-- The pinned window and the dropdown render separately: hovering the card renders it again from the state file.
local lastSync = 0
local function sync(state)
  if state ~= "true" or os.time() - lastSync < 1 then
    return
  end
  lastSync = os.time()
  render()
end
local refresh
local row = 0

-- Idle power: screens off and lock after minutes without input, kept in Noctalia's idle behaviors.
local idle = { screen = { on = false, min = 10 }, lock = { on = false, min = 15 }, draft = {}, note = nil, mode = "dim" }

local IDLE_APPLY = [[cs() { noctalia msg config-set "$@" >/dev/null || exit 1; }
cs idle.behavior.screen_off.action "'command'"
cs idle.behavior.screen_off.command '"noctabox screen-off"'
cs idle.behavior.screen_off.resume_command '"noctabox screen-on"'
cs idle.behavior.screen_off.enabled "$1"
cs idle.behavior.screen_off.timeout "$2"
cs idle.behavior.lock.action "'lock'"
cs idle.behavior.lock.enabled "$3"
cs idle.behavior.lock.timeout "$4"
cs idle.behavior.idle-behavior.enabled false]]

local MODES = {
  { "dim", "Dim", "Brightness and contrast of the monitors to 0 (DDC)" },
  { "black", "Black layer", "Black layer over every monitor" },
  { "both", "Both", "Dim and black layer" },
}

local function modeFile()
  return noctalia.getenv("HOME") .. "/.config/noctabox/screen-off-mode"
end

local function loadMode()
  local m = string.match(noctalia.readFile(modeFile()) or "", "%a+")
  idle.mode = (m == "black" or m == "both") and m or "dim"
end

local function setMode(m)
  idle.mode = m
  noctalia.mkdirAll(noctalia.getenv("HOME") .. "/.config/noctabox")
  noctalia.writeFile(modeFile(), m .. "\n")
  render()
end

local function hideFile()
  return noctalia.getenv("HOME") .. "/.config/noctabox/hide-cursor"
end

local function loadIdle()
  loadMode()
  if not idle.hideBusy then
    local st, sec = string.match(noctalia.readFile(hideFile()) or "", "^(%a+)%s+(%d+)")
    idle.hide = { on = st == "on", sec = tonumber(sec) or 5 }
  end
  for key, name in pairs({ screen = "screen_off", lock = "lock" }) do
    local t = toml.section("idle.behavior." .. name)
    idle[key].on = t.enabled == "true"
    local sec = tonumber(t.timeout)
    if sec and sec >= 60 then
      idle[key].min = math.floor(sec / 60)
    end
  end
end

local saveHide

local function hideSeconds()
  local n = tonumber(string.match(noctalia.string.trim(idle.hideDraft), "^%d+$"))
  return n and n >= 1 and n <= 3600 and n or nil
end

local function saveIdle()
  if idle.hideDraft and not hideSeconds() then
    idle.note = "Enter whole seconds, 1 to 3600"
    render()
    return false
  end
  for key, d in pairs(idle.draft) do
    local n = tonumber(string.match(noctalia.string.trim(d), "^%d+$"))
    if not n or n < 1 or n > 1440 then
      idle.note = "Enter whole minutes, 1 to 1440"
      render()
      return false
    end
    idle[key].min = n
  end
  idle.draft = {}
  if idle.hideDraft and saveHide() == false then
    return false
  end
  local s, l = idle.screen, idle.lock
  noctalia.runAsync({ "sh", "-c", IDLE_APPLY, "sh", tostring(s.on), tostring(s.min * 60), tostring(l.on), tostring(l.min * 60) }, function(r)
    idle.note = r.exitCode == 0 and "Saved" or "Could not save (noctalia msg config-set failed)"
    render()
  end)
  return true
end

saveHide = function()
  local h = idle.hide
  if idle.hideDraft then
    local n = hideSeconds()
    if not n then
      idle.note = "Enter whole seconds, 1 to 3600"
      render()
      return false
    end
    h.sec = n
    idle.hideDraft = nil
  end
  local args = h.on and { "noctabox", "hide-cursor", "on", tostring(h.sec) } or { "noctabox", "hide-cursor", "off" }
  idle.hideBusy = true
  noctalia.runAsync(args, function(r)
    idle.hideBusy = false
    idle.note = r.exitCode == 0 and "Saved" or "Could not save (noctabox hide-cursor failed)"
    render()
  end)
  return true
end

local function stop(id, col, action)
  kbd.stop(id, row, col, action)
end

local function localFile()
  return noctalia.getenv("HOME") .. "/.config/noctabox/config-paths.local"
end

local function statePath()
  local dir = noctalia.pluginDataDir()
  return dir and dir .. "/expanded" or nil
end

local function loadExpanded()
  local path = statePath()
  expanded = {}
  for l in string.gmatch((path and noctalia.readFile(path)) or "", "[^\n]+") do
    expanded[l] = true
  end
end

local function saveExpanded()
  local path = statePath()
  if not path then
    return
  end
  noctalia.mkdirAll(noctalia.pluginDataDir())
  local out = {}
  for g in pairs(expanded) do
    table.insert(out, g)
  end
  table.sort(out)
  noctalia.writeFile(path, table.concat(out, "\n") .. "\n")
end

local function localList()
  local raw = noctalia.readFile(localFile())
  local out = {}
  for l in string.gmatch(raw or "", "[^\n]+") do
    if not string.find(l, "^%s*#") then
      table.insert(out, l)
    end
  end
  return out
end

refresh = function()
  local all = {}
  for _, l in ipairs(DEFAULT) do
    table.insert(all, l)
  end
  for _, l in ipairs(localList()) do
    table.insert(all, l)
  end
  noctalia.runAsync({ "sh", "-c", PROBE, "sh", table.concat(all, "\n") }, function(result)
    entries = {}
    for l in string.gmatch(result.stdout or "", "[^\n]+") do
      local g, n, p, s, x = string.match(l, "^([^|]*)|([^|]*)|([^|]*)|(%a+)|(.*)$")
      if g then
        table.insert(entries, { group = g, name = n, path = p, state = s, note = x })
      end
    end
    render()
  end)
  noctalia.runAsync({ "noctalia", "msg", "plugins", "list" }, function(result)
    plugins = {}
    failed = {}
    stopped = {}
    for l in string.gmatch(noctalia.readFile((noctalia.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/noctabox-plugin-errors") or "", "[^\n]+") do
      failed[l] = true
    end
    for l in string.gmatch(result.stdout or "", "[^\n]+") do
      local id, state = string.match(l, "^(%S+) %[%S+%] %S+ (%a+)")
      if id and (state == "enabled" or string.sub(id, 1, 6) == "noctabox/") then
        table.insert(plugins, id)
        stopped[id] = state == "disabled" or nil
      end
    end
    for id in pairs(failed) do
      stopped[id] = true
      if not table.find(plugins, id) then
        table.insert(plugins, id)
      end
    end
    render()
    noctalia.runAsync({ "sh", "-c", WIDGET_IDS }, function(r)
      widgets = {}
      for id in string.gmatch(r.stdout or "", "[^\n]+") do
        widgets[id] = true
      end
      render()
      noctalia.runAsync({ "noctabox", "widget", "list" }, function(w)
        switches = {}
        local at = {}
        for line in string.gmatch(w.stdout or "", "[^\n]+") do
          local name, state = string.match(line, "^%S-:?([^:%s]+) %((%a+)%)$")
          if name then
            if not at[name] then
              at[name] = #switches + 1
              table.insert(switches, { name = name, on = false })
            end
            switches[at[name]].on = switches[at[name]].on or state == "on"
          end
        end
        render()
      end)
    end)
  end)
  noctalia.runAsync({ "sh", "-c", BUTTONS }, function(result)
    buttons = {}
    for l in string.gmatch(result.stdout or "", "[^\n]+") do
      local name, tip, left, middle, right, glyph = string.match(l, "^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
      if name then
        table.insert(buttons, { name = name, tooltip = tip, left = left, middle = middle, right = right, glyph = glyph })
      end
    end
    render()
  end)
  if not staticLoaded then
    staticLoaded = true
    noctalia.runAsync({ "sh", "-c", DEFAULTS }, function(result)
      defaults = {}
      for l in string.gmatch(result.stdout or "", "[^\n]+") do
        local name, tip, left, middle, right, glyph = string.match(l, "^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
        if name then
          defaults[name] = { tooltip = tip, left = left, middle = middle, right = right, glyph = glyph }
        end
      end
      render()
    end)
    greeter.probe(render)
    noctalia.runAsync({ "sh", "-c", "command -v fittsmon-wl" }, function(result)
      hasFitts = (result.stdout or "") ~= ""
      render()
    end)
    noctalia.runAsync({ "sh", "-c", PANELS }, function(result)
      panels = {}
      for l in string.gmatch(result.stdout or "", "[^\n]+") do
        local id, panelId = string.match(l, "^([^:]+):(.+)$")
        if id then
          panels[id] = panels[id] or {}
          table.insert(panels[id], panelId)
        end
      end
      render()
    end)
  end
end

local RELOAD = [[
ERR="${XDG_RUNTIME_DIR:-/tmp}/noctabox-plugin-errors"
pin="$1"; shift
touch "$ERR"
for id in "$@"; do
  noctalia msg plugins disable "$id" >/dev/null 2>&1
  out=$(noctalia msg plugins enable "$id" 2>&1)
  grep -vxF "$id" "$ERR" >"$ERR.$$"; mv "$ERR.$$" "$ERR"
  case "$out" in error*) echo "$id" >>"$ERR" ;; esac
done
if [ -n "$pin" ]; then sleep 0.5; noctalia msg plugin "$pin" all show; fi
]]

-- Reloading configs itself ends this script's panel: it goes last and a pinned window is reopened.
local function reloadPlugins(ids)
  local list, self = {}, false
  for _, id in ipairs(ids) do
    if id == "noctabox/configs" then
      self = true
    else
      table.insert(list, id)
    end
  end
  if self then
    table.insert(list, "noctabox/configs")
  end
  local pin = pinned and "noctabox/configs:pin" or ""
  noctalia.runAsync({ "setsid", "-f", "sh", "-c", RELOAD, "sh", pin, table.unpack(list) }, function()
    refresh()
  end)
end

local function addCustom()
  local path = string.gsub(string.gsub(newPath, "[|\n]", ""), "^%s+", "")
  path = string.gsub(path, "%s+$", "")
  local name = string.gsub(newName ~= "" and newName or (string.match(path, "([^/]+)/*$") or ""), "[|\n]", " ")
  if name == "" or path == "" then
    noctalia.notify("Configs", "Enter a name and a path")
    return
  end
  local raw = noctalia.readFile(localFile()) or ""
  if raw ~= "" and string.sub(raw, -1) ~= "\n" then
    raw = raw .. "\n"
  end
  local note = string.sub(noctalia.string.trim((string.gsub(newNote, "[|\n]", " "))), 1, 60)
  noctalia.writeFile(localFile(), raw .. "Custom|" .. name .. "|-|" .. path .. (note ~= "" and "|" .. note or "") .. "\n")
  newName, newPath, newNote = "", "", ""
  noteNonce += 1
  refresh()
end

local function pastePath(thenAdd)
  noctalia.runAsync({ "sh", "-c", PASTE }, function(result)
    local p = string.gsub(result.stdout or "", "%s+$", "")
    if p == "" then
      noctalia.notify("Configs", "Copy a file in the file manager first")
      return
    end
    newPath = p
    if thenAdd then
      addCustom()
    else
      render()
    end
  end)
end

local function renameNote(name, path, note)
  local home = noctalia.getenv("HOME")
  local prefix = "Custom|" .. name .. "|"
  local out = {}
  local done = false
  note = string.sub(noctalia.string.trim((string.gsub(note, "[|\n]", " "))), 1, 60)
  for l in string.gmatch(noctalia.readFile(localFile()) or "", "[^\n]+") do
    local cmd, raw = string.match(l, "^[^|]*|[^|]*|([^|]*)|([^|]*)")
    raw = raw or ""
    if not done and string.sub(l, 1, #prefix) == prefix and string.gsub(raw, "^~", home) == path then
      done = true
      l = prefix .. cmd .. "|" .. raw .. (note ~= "" and "|" .. note or "")
    end
    table.insert(out, l)
  end
  noctalia.writeFile(localFile(), table.concat(out, "\n") .. "\n")
  editUid = nil
  refresh()
end

local function removeCustom(name, path)
  local home = noctalia.getenv("HOME")
  local prefix = "Custom|" .. name .. "|"
  local out = {}
  local done = false
  for l in string.gmatch(noctalia.readFile(localFile()) or "", "[^\n]+") do
    local raw = string.match(l, "^[^|]*|[^|]*|[^|]*|([^|]*)") or ""
    raw = string.gsub(raw, "^~", home)
    if not done and string.sub(l, 1, #prefix) == prefix and raw == path then
      done = true
    else
      table.insert(out, l)
    end
  end
  noctalia.writeFile(localFile(), #out > 0 and table.concat(out, "\n") .. "\n" or "")
  refresh()
end

local function tomlString(s)
  local flat = string.gsub(s, "[\t\r\n]", " ")
  local esc = string.gsub(flat, '[\\"]', "\\%0")
  return '"' .. esc .. '"'
end

-- Noctalia runs a click action only as "exec <command>"; "none" disables it.
local function action(v)
  v = string.gsub(v, "^%s+", "")
  if v == "" then
    return "none"
  end
  if v == "none" or string.match(v, "^exec%s") then
    return v
  end
  return "exec " .. v
end

-- config-set arguments for the fields of values that differ from the live button; an empty click action becomes "none", an empty icon is ignored.
local function changes(b, values)
  local out = {}
  for _, f in ipairs(FIELDS) do
    local key = f[1]
    local live = b[key]
    local v = values[key]
    if key ~= "tooltip" and key ~= "glyph" then
      -- untouched click actions are checked too, so an old one without exec gets fixed on Save
      v = action(v ~= nil and v or live)
    end
    local same = v == nil or v == live or (key == "glyph" and v == "") or (v == "none" and live == "")
    if not same then
      table.insert(out, f[3])
      table.insert(out, tomlString(v))
    end
  end
  return out
end

local function card(rows, onHover)
  return ui.column({ fill = "surface_variant", radius = 10, padding = 8, gap = 4, border = "primary", borderWidth = 1, onHover = onHover }, rows)
end

local function draftOf(name)
  drafts[name] = drafts[name] or {}
  return drafts[name]
end

-- What the fields show now: the edit if there is one, else the live value.
local function shown(b)
  local d = draftOf(b.name)
  local out = {}
  for _, f in ipairs(FIELDS) do
    local key = f[1]
    out[key] = d[key] ~= nil and d[key] or b[key]
  end
  return out
end

-- A new key rebuilds the input, which otherwise keeps the text it already shows.
local function fill(b, values)
  version[b.name] = (version[b.name] or 0) + 1
  local d = draftOf(b.name)
  for _, f in ipairs(FIELDS) do
    d[f[1]] = values[f[1]] or ""
  end
end

-- Reset and Undo only fill the fields; Save is what writes.
local function resetFields(b)
  local now = shown(b)
  local same = true
  for _, f in ipairs(FIELDS) do
    if now[f[1]] ~= (defaults[b.name][f[1]] or "") then
      same = false
    end
  end
  if not same then
    prev[b.name] = now
  end
  fill(b, defaults[b.name])
  render()
end

-- Swaps the fields with the values before the last Reset or Undo, so a second click goes back.
local function undoFields(b)
  local before = prev[b.name]
  if not before then
    return
  end
  prev[b.name] = shown(b)
  fill(b, before)
  render()
end

local function saveButton(b)
  local args = changes(b, draftOf(b.name))
  if #args == 0 then
    noctalia.notify("Configs", b.name .. ": nothing to save")
    return
  end
  noctalia.runAsync({ "sh", "-c", SAVE, "sh", b.name, table.unpack(args) }, function(result)
    if result.exitCode == 0 then
      for k in pairs(draftOf(b.name)) do
        drafts[b.name][k] = nil
      end
      prev[b.name] = nil
      version[b.name] = (version[b.name] or 0) + 1
      noctalia.notify("Configs", b.name .. " saved")
    else
      noctalia.notify("Configs", "Saving " .. b.name .. " failed; your edits are kept")
    end
    refresh()
  end)
end

local function removeButton(b)
  noctalia.runAsync({ "sh", "-c", REMOVE, "sh", b.name }, function(result)
    confirmRemove[b.name] = nil
    if result.exitCode == 0 then
      expanded["bb-" .. b.name] = nil
      drafts[b.name] = nil
      prev[b.name] = nil
      version[b.name] = nil
      saveExpanded()
      noctalia.notify("Configs", b.name .. " removed from the bar")
    elseif result.exitCode == 4 then
      noctalia.notify("Configs", b.name .. " is not in the bar")
    else
      noctalia.notify("Configs", "Removing " .. b.name .. " failed")
    end
    refresh()
  end)
end

local function moveButton(b, dir)
  if moving then
    return
  end
  moving = true
  noctalia.runAsync({ "sh", "-c", MOVE, "sh", b.name, dir }, function(result)
    moving = false
    if result.exitCode ~= 0 and result.exitCode ~= 5 then
      noctalia.notify("Configs", "Moving " .. b.name .. " failed")
    end
    refresh()
  end)
end

local function addButton()
  local name = newBtn.name
  if not string.match(name, "^[%w_-]+$") then
    noctalia.notify("Configs", "Name: letters, digits, - and _ only")
    return
  end
  if newBtn.glyph == "" then
    noctalia.notify("Configs", "Enter an icon name")
    return
  end
  local argv = { "sh", "-c", ADD, "sh", name,
    "type", tomlString("custom_button"), "color", tomlString("on_surface"), "capsule", "false" }
  for _, f in ipairs(FIELDS) do
    local v = newBtn[f[1]]
    if f[1] ~= "tooltip" and f[1] ~= "glyph" then
      v = action(v)
    end
    table.insert(argv, f[3])
    table.insert(argv, tomlString(v))
  end
  noctalia.runAsync(argv, function(result)
    if result.exitCode == 0 then
      noctalia.notify("Configs", name .. " added to the bar")
      for k in pairs(newBtn) do
        newBtn[k] = ""
      end
      newBtnVersion += 1
    elseif result.exitCode == 3 then
      noctalia.notify("Configs", name .. " is already a widget that is not a button; pick another name")
    else
      noctalia.notify("Configs", "Adding " .. name .. " failed")
    end
    refresh()
  end)
end

local viewer = nil
local logoStyle = nil
local logoArmed = false
local logoArmToken = 0
local LOGO_STYLES = { { "moonbox", "Moonbox", "noctabox-logo.svg" }, { "custom", "Custom", "noctabox-logo-custom.svg" } }
local LOGO_PICK = [[p=$(yad --file --center --width=1000 --height=650 --title="Logo (SVG)" --file-filter="SVG | *.svg" --filename="$HOME/Pictures/")
if [ -n "$p" ]; then noctabox logo "$p" >/dev/null || notify-send -a Configs "Logo" "Could not use that file"; fi]]

-- ui.image caches by path and these files are rewritten in place: show a copy named after its content.
local previews = {}
local function preview(file)
  local body = noctalia.readFile(file)
  local dir = noctalia.pluginDataDir()
  if not (body and body ~= "" and dir) then
    return file
  end
  local c = previews[file]
  if c and c.body == body then
    return c.path
  end
  local sum = 0
  for i = 1, #body do
    sum = (sum * 31 + string.byte(body, i)) % 4294967291
  end
  noctalia.mkdirAll(dir)
  local path = dir .. "/preview-" .. string.format("%x-%d", sum, #body) .. ".svg"
  if not noctalia.writeFile(path, body) then
    return file
  end
  if c and c.path ~= path then
    noctalia.removeFile(c.path)
  end
  previews[file] = { body = body, path = path }
  return path
end

local function loadLogo()
  noctalia.runAsync({ "noctabox", "logo" }, function(result)
    logoStyle = noctalia.string.trim(result.stdout or "")
    render()
  end)
end

local function setLogo(style)
  local args = { "noctabox", "logo", style }
  logoArmed = false
  noctalia.runAsync(args, function(result)
    if result.exitCode ~= nil and result.exitCode ~= 0 then
      noctalia.notify("Configs", "Could not switch the logo: " .. noctalia.string.trim(result.stderr or ""))
    end
    loadLogo()
  end)
end

local function loadViewer()
  noctalia.runAsync({ "noctabox", "image-viewer" }, function(result)
    viewer = noctalia.string.trim(result.stdout or "")
    render()
  end)
end

local function setViewer(choice)
  noctalia.runAsync({ "noctabox", "image-viewer", choice }, function(result)
    if result.exitCode ~= nil and result.exitCode ~= 0 then
      noctalia.notify("Configs", noctalia.string.trim(result.stderr or ""))
    end
    loadViewer()
  end)
end

local function open(path)
  noctalia.runAsync({ "setsid", "-f", "sh", "-c", OPEN, "sh", path })
end

local function show(path)
  noctalia.runAsync({ "setsid", "-f", "sh", "-c", SHOW, "sh", path })
end

local function entryRow(e)
  row += 1
  local uid = e.group .. "|" .. e.name .. "|" .. e.path
  local function showIt() show(e.path) end
  local function openIt() open(e.path) end
  local function removeIt() removeCustom(e.name, e.path) end
  stop("f" .. uid, 1, showIt)
  stop("o" .. uid, 2, openIt)
  local labelColor = e.state == "ok" and "on_surface" or "on_surface_variant"
  local shown = e.note ~= "" and e.note or e.name
  local head
  if e.group ~= "Custom" then
    head = ui.label({ text = shown, color = labelColor, maxLines = 1, flexGrow = 1, tooltip = e.path })
  elseif editUid == uid then
    local function save() renameNote(e.name, e.path, editText) end
    head = ui.row({ gap = 4, align = "center", flexGrow = 1 }, {
      ui.input({ key = "edit" .. uid, focus = true, value = editText, placeholder = "comment", controlSize = "sm", frameVisible = true, flexGrow = 1, onChange = function(t) editText = t end, onSubmit = save }),
      ui.button({ key = "editok" .. uid, glyph = "check", variant = "primary", controlSize = "sm", tooltip = "Save the comment", onClick = save }),
      ui.button({ key = "editno" .. uid, glyph = "x", variant = "ghost", controlSize = "sm", tooltip = "Cancel", onClick = function()
        editUid = nil
        render()
      end }),
    })
  else
    head = ui.button({ key = "ed" .. uid, text = shown, variant = "ghost", controlSize = "sm", contentAlign = "start", maxLines = 1, flexGrow = 1, tooltip = e.path .. "\nClick: change the comment", onClick = function()
      editUid, editText = uid, e.note
      render()
    end })
  end
  local items = {
    head,
    ui.button({ key = "f" .. uid, glyph = "folder", selected = kbd.sel("f" .. uid), variant = "ghost", controlSize = "sm", tooltip = "Show in file manager", onClick = showIt }),
    ui.button({
      key = "o" .. uid,
      selected = kbd.sel("o" .. uid),
      glyph = "pencil",
      variant = "ghost",
      controlSize = "sm",
      tooltip = e.state == "ok" and e.path or e.path .. " (missing)",
      onClick = openIt,
    }),
  }
  if e.name == "autostart" or e.name == "autostart.local" then
    table.insert(items, 2, ui.button({ key = "as" .. uid, glyph = "rocket", variant = "ghost", controlSize = "sm", tooltip = "Open the Autostart panel", onClick = function() noctalia.runAsync({ "noctalia", "msg", "panel-open", "noctabox/autostart:main" }) end }))
  end
  if e.name == "bar.toml" then
    table.insert(items, 2, ui.button({ key = "bs" .. uid, glyph = "layout-navbar", variant = "ghost", controlSize = "sm", tooltip = "Open the Bars panel", onClick = function() noctalia.runAsync({ "noctalia", "msg", "panel-open", "noctabox/bars:main" }) end }))
  end
  if e.group == "Custom" then
    stop("x" .. uid, 3, removeIt)
    table.insert(items, ui.button({ key = "x" .. uid, selected = kbd.sel("x" .. uid), glyph = "trash", variant = "ghost", controlSize = "sm", tooltip = "Remove from the list", onClick = removeIt }))
  end
  return ui.row({ gap = 6, align = "center" }, items)
end

render = function()
  kbd.begin()
  row = 0
  local cards = {}
  local order = {}
  local groups = {}
  for _, e in ipairs(entries) do
    if not groups[e.group] then
      groups[e.group] = {}
      table.insert(order, e.group)
    end
    table.insert(groups[e.group], e)
  end
  -- Terminals and Tools are picked by name; the labwc, Noctalia and Custom lists keep their own order.
  for _, g in ipairs({ "Terminals", "Tools" }) do
    if groups[g] then
      table.sort(groups[g], function(x, y) return string.lower(x.name) < string.lower(y.name) end)
    end
  end
  for i, g in ipairs(order) do
    if g == "Custom" then
      table.remove(order, i)
      break
    end
  end
  table.insert(order, "Custom")

  local function toggle(name)
    expanded[name] = not expanded[name] or nil
    saveExpanded()
    render()
  end

  local function collapseAll()
    expanded = {}
    saveExpanded()
    render()
  end

  local function pinOrClose()
    pinSide.close("configs", pinned)
    if not pinned then
      pinSide.toggle("configs")
    end
  end
  local function moveSide()
    pinSide.swap("configs", pinned)
  end
  local function runLabwc()
    noctalia.runAsync({ "labwc", "--reconfigure" })
  end
  local function runFitts()
    pinSide.close("configs", pinned)
    noctalia.runAsync({ "noctabox", "fitts" })
  end
  local function runNoctalia()
    noctalia.runAsync({ "noctalia", "msg", "config-reload" })
  end
  local function reloadAll()
    local running = {}
    for _, id in ipairs(plugins) do
      if not stopped[id] or failed[id] then
        table.insert(running, id)
      end
    end
    if #running > 0 then
      reloadPlugins(running)
    end
  end

  row += 1
  stop("collapse", 0, collapseAll)
  stop("refresh", 1, refresh)
  if pinned then
    stop("swap", 2, moveSide)
  end
  stop("pin", 3, pinOrClose)
  local pinBtn = ui.button({ key = "pin", selected = kbd.sel("pin"), glyph = pinned and "x" or "pin", variant = "outline", controlSize = "sm", tooltip = pinned and "Close" or "Pin window", onClick = pinOrClose })
  local titleItems = {
    logo(),
    ui.label({ text = "Configs" }),
    ui.label({ text = pinned and hotkey("noctabox pinned configs") or "", color = "outline_variant" }),
    ui.spacer({ flexGrow = 1 }),
    pinBtn,
  }
  if not pinned then
    table.insert(titleItems, ui.button({ glyph = "x", variant = "outline", controlSize = "sm", tooltip = "Close", onClick = function() panel.close() end }))
  end
  local title = ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, titleItems)
  local top = ui.row({ gap = 6, align = "center" }, {
    ui.spacer({ flexGrow = 1 }),
    ui.button({ key = "collapse", selected = kbd.sel("collapse"), glyph = "chevrons-up", variant = "outline", controlSize = "sm", tooltip = "Collapse all sections", onClick = collapseAll }),
    ui.button({ key = "refresh", selected = kbd.sel("refresh"), glyph = "refresh", variant = "outline", controlSize = "sm", tooltip = "Refresh", onClick = function() staticLoaded = false; idle.note = nil; refresh() end }),
    pinned and pinSide.dockButton("configs", pinned, render) or ui.spacer({ width = 0 }),
    pinned and pinSide.panelButton("configs", "main") or ui.spacer({ width = 0 }),
    pinned and ui.button({ key = "swap", selected = kbd.sel("swap"), glyph = "arrows-left-right", variant = "outline", controlSize = "sm", tooltip = "Move to the other side", onClick = moveSide }) or ui.spacer({ width = 0 }),
  })

  row += 1
  stop("labwc", 1, runLabwc)
  if hasFitts then stop("fitts", 2, runFitts) end
  stop("noctalia", hasFitts and 3 or 2, runNoctalia)
  local reloadBtns = {
    ui.button({ key = "labwc", selected = kbd.sel("labwc"), text = "labwc", glyph = "refresh", variant = "ghost", controlSize = "sm", flexGrow = 1, tooltip = "Apply changes to rc.xml, menu.xml and themerc without logging out", onClick = runLabwc }),
    ui.button({ key = "noctalia", selected = kbd.sel("noctalia"), text = "Noctalia", glyph = "refresh", variant = "ghost", controlSize = "sm", flexGrow = 1, tooltip = "Apply changes to the bar, widget tooltips and click actions", onClick = runNoctalia }),
  }
  if hasFitts then
    table.insert(reloadBtns, 2, ui.button({ key = "fitts", selected = kbd.sel("fitts"), glyph = "mouse", variant = "ghost", controlSize = "sm", tooltip = "Show what the screen edges and corners do (fittsmon)", onClick = runFitts }))
  end
  local reload = ui.row({ gap = 6 }, reloadBtns)
  -- Without solid panels this part would let the wallpaper through.
  local bar = ui.column({ fill = "surface", radius = 10, padding = 8, gap = 4 }, { top, reload })

  local sideOpen = expanded["Pinned windows"]
  row += 1
  stop("h-side", 1, function() toggle("Pinned windows") end)
  local sideRows = {
    ui.button({
      key = "h-side",
      selected = kbd.sel("h-side"),
      text = "Pinned windows",
      glyph = sideOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      onClick = function() toggle("Pinned windows") end,
    }),
  }
  if sideOpen then
    for _, pl in ipairs(PINNED_PLUGINS) do
      row += 1
      local current = pinSide.get(pl[1])
      local function sideButton(value, text, col)
        local function pick()
          pinSide.set(pl[1], value)
          render()
        end
        local id = "p-" .. pl[1] .. value
        stop(id, col, pick)
        return ui.button({
          key = id,
          selected = kbd.sel(id),
          text = text,
          variant = current == value and "primary" or "ghost",
          controlSize = "sm",
          tooltip = "An open window moves after you close and reopen it",
          onClick = pick,
        })
      end
      table.insert(sideRows, ui.row({ gap = 6, align = "center" }, {
        ui.label({ text = pl[2] }),
        ui.spacer({ flexGrow = 1 }),
        sideButton("left", "Left", 1),
        sideButton("right", "Right", 2),
      }))
    end
  end
  table.insert(cards, card(sideRows))

  local function pluginRows(list, into)
    for _, id in ipairs(list) do
      row += 1
      local open = expanded["pc-" .. id]
      local function toggleOne()
        toggle("pc-" .. id)
      end
      stop("pl-" .. id, 1, toggleOne)
      table.insert(into, ui.button({ key = "pl-" .. id, selected = kbd.sel("pl-" .. id), text = stopped[id] and (id .. "  (stopped)") or id, glyph = failed[id] and "alert-circle" or (open and "point-filled" or "point"), variant = failed[id] and "destructive" or (open and "outline" or "ghost"), controlSize = "sm", contentAlign = "start", tooltip = failed[id] and "Failed to load; open it and reload" or nil, onClick = toggleOne }))
      if open then
        local function reloadOne()
          reloadPlugins({ id })
        end
        row += 1
        stop("rl-" .. id, 1, reloadOne)
        local lines = {
          ui.button({ key = "rl-" .. id, selected = kbd.sel("rl-" .. id), text = "Reload", glyph = "refresh", variant = "ghost", controlSize = "sm", tooltip = "Restart after editing its plugin.toml or Lua files", onClick = reloadOne }),
        }
        local cmds = {
          { "start", "noctalia msg plugins enable " .. id, "Start: load the plugin" },
          { "stop", "noctalia msg plugins disable " .. id, "Stop: unload the plugin" },
          { "reload", "noctalia msg plugins disable " .. id .. " && noctalia msg plugins enable " .. id, "Reload: stop, then start" },
        }
        if not stopped[id] then
          for _, p in ipairs(panels[id] or {}) do
            table.insert(cmds, { "toggle-" .. p, "noctalia msg panel-toggle " .. id .. ":" .. p, "Toggle the " .. p .. " panel" })
          end
        end
        local short = string.match(id, "^noctabox/(.+)$")
        if not stopped[id] and short and PINNABLE[short] then
          table.insert(cmds, { "pinned", "noctabox pinned " .. short, "Toggle the pinned window" })
        end
        for _, c in ipairs(cmds) do
          row += 1
          local function copy()
            noctalia.runAsync({ "wl-copy", "--", c[2] }, function(result)
              if result.exitCode == 0 then
                noctalia.notify("Command copied", c[2])
              else
                noctalia.copyToClipboard(c[2], "text/plain")
                noctalia.notify("Command added to clipboard history", "Install wl-clipboard to paste it directly")
              end
            end)
          end
          stop("cp-" .. id .. c[1], 1, copy)
          table.insert(lines, ui.row({ gap = 6, align = "center" }, {
            ui.column({ gap = 0, flexGrow = 1 }, {
              ui.label({ text = c[3], fontSize = 13, fontWeight = "bold", color = "on_surface_variant" }),
              ui.label({ text = c[2], fontSize = 13, color = "hover" }),
            }),
            ui.button({ key = "cp-" .. id .. c[1], selected = kbd.sel("cp-" .. id .. c[1]), glyph = "copy", variant = "ghost", controlSize = "sm", tooltip = "Copy the command", onClick = copy }),
          }))
        end
        table.insert(into, ui.column({ fill = "surface", radius = 6, padding = 8, gap = 4 }, lines))
      end
    end
  end

  local plugOpen = expanded["Plugins"]
  row += 1
  stop("h-plug", 1, function() toggle("Plugins") end)
  stop("reload-all", 2, reloadAll)
  local plugRows = {
    ui.row({ gap = 6, align = "center" }, {
      ui.button({
        key = "h-plug",
        selected = kbd.sel("h-plug"),
        text = "Plugins",
        flexGrow = 1,
        glyph = plugOpen and "chevron-down" or "chevron-right",
        variant = "outline",
        controlSize = "sm",
        contentAlign = "start",
        tooltip = "Click a plugin for its commands and a reload button",
        onClick = function() toggle("Plugins") end,
      }),
      ui.button({ key = "reload-all", selected = kbd.sel("reload-all"), text = "Reload all", glyph = "refresh", variant = "ghost", controlSize = "sm", tooltip = "Restart every enabled plugin; failed ones turn red", onClick = reloadAll }),
    }),
  }
  local plugList, widgetList = {}, {}
  local sorted = { table.unpack(plugins) }
  table.sort(sorted)
  for _, id in ipairs(sorted) do
    table.insert(widgets[id] and widgetList or plugList, id)
  end
  if plugOpen then
    pluginRows(plugList, plugRows)
  end
  table.insert(cards, card(plugRows))

  local widOpen = expanded["Widgets"]
  row += 1
  stop("h-wid", 1, function() toggle("Widgets") end)
  local widRows = {
    ui.button({
      key = "h-wid",
      selected = kbd.sel("h-wid"),
      text = "Widgets",
      glyph = widOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Desktop widgets: click one for its commands and a reload button",
      onClick = function() toggle("Widgets") end,
    }),
  }
  if widOpen then
    for _, w in ipairs(switches) do
      table.insert(widRows, ui.row({ gap = 8, align = "center" }, {
        ui.label({ text = w.name == "today" and "Todo today" or (string.upper(string.sub(w.name, 1, 1)) .. string.sub(w.name, 2)), flexGrow = 1, color = "on_surface" }),
        ui.toggle({ checked = w.on, onChange = function(v)
          w.on = v == true or v == "true"
          noctalia.runAsync({ "noctabox", "widget", w.on and "on" or "off", w.name }, function() refresh() end)
        end }),
      }))
    end
    for _, w in ipairs(widgetradius.rows(render, pinned)) do
      table.insert(widRows, w)
    end
    pluginRows(widgetList, widRows)
  end
  table.insert(cards, card(widRows))

  local logoOpen = expanded["Logo"]
  row += 1
  stop("h-logo", 1, function() toggle("Logo") end)
  local logoRows = {
    ui.button({
      key = "h-logo",
      selected = kbd.sel("h-logo"),
      text = "Logo",
      glyph = logoOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      onClick = function() toggle("Logo") end,
    }),
  }
  if logoOpen then
    local share = noctalia.getenv("HOME") .. "/.local/share/noctabox/"
    local choices = {}
    for _, st in ipairs(LOGO_STYLES) do
      local on = logoStyle == st[1]
      local file = share .. st[3]
      if st[1] ~= "custom" or noctalia.readFile(file) ~= nil then
        if #choices % 3 == 0 then
          row += 1
        end
        -- Your own logo: click it once to use it, click it again to delete it.
        local function act()
          if st[1] ~= "custom" or not on then
            setLogo(st[1])
          elseif logoArmed then
            setLogo("remove")
          else
            logoArmed = true
            logoArmToken += 1
            local token = logoArmToken
            noctalia.runAsync({ "sleep", "8" }, function()
              if logoArmed and token == logoArmToken then
                logoArmed = false
                render()
              end
            end)
            render()
          end
        end
        local sure = st[1] == "custom" and on and logoArmed
        stop("logo-" .. st[1], #choices % 3 + 1, act)
        table.insert(choices, ui.column({ key = "lc-" .. st[1], gap = 2, align = "center", flexGrow = 1 }, {
          ui.image({ path = preview(file), width = 40, height = 40, fit = "contain" }),
          ui.button({ key = "logo-" .. st[1], selected = kbd.sel("logo-" .. st[1]), text = sure and "Delete?" or ((on and "✓ " or "") .. st[2]), variant = sure and "destructive" or (on and "outline" or "ghost"), controlSize = "sm", tooltip = st[1] == "custom" and (on and "Click again to delete this logo" or nil) or nil, onClick = act }),
        }))
      end
    end
    -- Three per row so the names have room; short rows are padded so cells keep their width.
    for i = 1, #choices, 3 do
      local cells = { table.unpack(choices, i, math.min(i + 2, #choices)) }
      while #cells < 3 do
        table.insert(cells, ui.spacer({ flexGrow = 1 }))
      end
      table.insert(logoRows, ui.row({ key = "lr-" .. i, gap = 4 }, cells))
    end
    -- setsid: runAsync ends a long command, which closed the file dialog. A pinned window stays open and polls until the dialog is gone; the dropdown closes, so the script reopens it at the end.
    local function waitPicker()
      noctalia.runAsync({ "sh", "-c", "sleep 2; pgrep -f 'Logo [(]SVG[)]' >/dev/null && echo busy" }, function(result)
        if string.find(result.stdout or "", "busy", 1, true) then
          waitPicker()
        else
          loadLogo()
        end
      end)
    end
    local function pick()
      if pinned then
        noctalia.runAsync({ "setsid", "-f", "sh", "-c", LOGO_PICK })
        waitPicker()
      else
        noctalia.runAsync({ "setsid", "-f", "sh", "-c", LOGO_PICK .. "\nnoctalia msg panel-close; noctalia msg panel-open noctabox/configs:main" })
      end
    end
    row += 1
    stop("logo-add", 1, pick)
    table.insert(logoRows, ui.button({ key = "logo-add", selected = kbd.sel("logo-add"), text = "Add SVG", glyph = "plus", variant = "ghost", controlSize = "sm", tooltip = "Pick your own SVG file as the logo", onClick = pick }))
  end
  table.insert(cards, card(logoRows))

  local imgOpen = expanded["Images"]
  row += 1
  stop("h-img", 1, function() toggle("Images") end)
  local imgRows = {
    ui.button({
      key = "h-img",
      selected = kbd.sel("h-img"),
      text = "Images",
      glyph = imgOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "What screenshots and pictures open in. Annotate is Noctalia's default; Viewer is your own viewer, or pix. A default viewer you set applies in both",
      onClick = function() toggle("Images") end,
    }),
  }
  if imgOpen then
    row += 1
    local buttons = {}
    for col, c in ipairs({ { "annotate", "Annotate" }, { "viewer", "Viewer" } }) do
      local function act() setViewer(c[1]) end
      stop("iv-" .. c[1], col, act)
      table.insert(buttons, ui.button({ key = "iv-" .. c[1], selected = kbd.sel("iv-" .. c[1]), text = (viewer == c[1] and "✓ " or "") .. c[2], variant = viewer == c[1] and "outline" or "ghost", controlSize = "sm", flexGrow = 1, onClick = act }))
    end
    table.insert(imgRows, ui.row({ gap = 4 }, buttons))
  end
  table.insert(cards, card(imgRows))

  local pwrOpen = expanded["Power"]
  if pwrOpen then
    loadIdle()
  end
  row += 1
  stop("h-pwr", 1, function() toggle("Power") end)
  local pwrRows = {
    ui.button({
      key = "h-pwr",
      selected = kbd.sel("h-pwr"),
      text = "Power",
      glyph = pwrOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Idle: turn the screens off and lock after some minutes",
      onClick = function() toggle("Power") end,
    }),
  }
  if pwrOpen then
    for _, e in ipairs({ { "screen", "Screens off" }, { "lock", "Lock screen" } }) do
      local k = e[1]
      table.insert(pwrRows, ui.row({ key = "pw-" .. k, gap = 8, align = "center" }, {
        ui.label({ text = e[2], flexGrow = 1 }),
        ui.input({ key = "pwin-" .. k .. idle[k].min, value = idle.draft[k] or tostring(idle[k].min), width = 64, controlSize = "sm", frameVisible = true, tooltip = "Minutes without input", onChange = function(t) idle.draft[k] = t end, onSubmit = saveIdle }),
        ui.label({ text = "min", color = "on_surface_variant" }),
        ui.toggle({ key = "pwt-" .. k, checked = idle[k].on, onChange = function(v)
          local was = idle[k].on
          idle[k].on = v == true or v == "true"
          if saveIdle() == false then
            idle[k].on = was
          end
        end }),
      }))
    end
    table.insert(pwrRows, ui.row({ key = "pw-hide", gap = 8, align = "center" }, {
      ui.label({ text = "Hide pointer", flexGrow = 1 }),
      ui.input({ key = "pwin-hide" .. idle.hide.sec, value = idle.hideDraft or tostring(idle.hide.sec), width = 64, controlSize = "sm", frameVisible = true, tooltip = "Seconds without input; keep it below the screen-off and lock times", onChange = function(t) idle.hideDraft = t end, onSubmit = saveHide }),
      ui.label({ text = "sec", color = "on_surface_variant" }),
      ui.toggle({ key = "pwt-hide", checked = idle.hide.on, onChange = function(v)
        local was = idle.hide.on
        idle.hide.on = v == true or v == "true"
        if saveHide() == false then
          idle.hide.on = was
        end
      end }),
    }))
    local modes = {}
    for _, m in ipairs(MODES) do
      local on = idle.mode == m[1]
      table.insert(modes, ui.button({ key = "pm-" .. m[1] .. (on and "1" or "0"), text = m[2], glyph = on and "check" or nil, variant = on and "primary" or "ghost", controlSize = "sm", tooltip = m[3], onClick = function() setMode(m[1]) end }))
    end
    table.insert(pwrRows, ui.label({ text = "Screens off by", color = "on_surface_variant" }))
    table.insert(pwrRows, ui.row({ gap = 6 }, modes))
    row += 1
    stop("pw-save", 1, saveIdle)
    table.insert(pwrRows, ui.row({ gap = 8, align = "center" }, {
      ui.button({ key = "pw-save", selected = kbd.sel("pw-save"), text = "Save", glyph = "device-floppy", variant = "ghost", controlSize = "sm", onClick = saveIdle }),
      ui.label({ text = idle.note or "", color = "on_surface_variant", fontSize = 12 }),
    }))
  end
  table.insert(cards, card(pwrRows, sync))

  local lockOpen = expanded["Lockscreen"]
  row += 1
  stop("h-lock", 1, function() toggle("Lockscreen") end)
  local lockRows = {
    ui.button({
      key = "h-lock",
      selected = kbd.sel("h-lock"),
      text = "Lockscreen",
      glyph = lockOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Background, tint and transition of the lock screen",
      onClick = function() toggle("Lockscreen") end,
    }),
  }
  if lockOpen then
    for _, w in ipairs(lockscreen.rows(render, pinned)) do
      table.insert(lockRows, w)
    end
  end
  table.insert(cards, card(lockRows, sync))

  local scaleOpen = expanded["Text size"]
  row += 1
  stop("h-scale", 1, function() toggle("Text size") end)
  local scaleRows = {
    ui.button({
      key = "h-scale",
      selected = kbd.sel("h-scale"),
      text = "Text size",
      glyph = scaleOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Make text and widgets of the whole shell smaller or larger",
      onClick = function() toggle("Text size") end,
    }),
  }
  if scaleOpen then
    for _, w in ipairs(uiscale.rows(render)) do
      table.insert(scaleRows, w)
    end
  end
  table.insert(cards, card(scaleRows, sync))

  if solidpanels.visible() then
    local solidOpen = expanded["Solid panels"]
    row += 1
    stop("h-solid", 1, function() toggle("Solid panels") end)
    local solidRows = {
      ui.button({
        key = "h-solid",
        selected = kbd.sel("h-solid"),
        text = "Solid panels",
        glyph = solidOpen and "chevron-down" or "chevron-right",
        variant = "outline",
        controlSize = "sm",
        contentAlign = "start",
        tooltip = "Keep the panels solid when the bar is transparent",
        onClick = function() toggle("Solid panels") end,
      }),
    }
    if solidOpen then
      for _, w in ipairs(solidpanels.rows(render)) do
        table.insert(solidRows, w)
      end
    end
    table.insert(cards, card(solidRows, sync))
  end

  local postOpen = expanded["Post-its"]
  row += 1
  stop("h-post", 1, function() toggle("Post-its") end)
  local postRows = {
    ui.button({
      key = "h-post",
      selected = kbd.sel("h-post"),
      text = "Post-its",
      glyph = postOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "What the post-its on the desktop show (W-A-y)",
      onClick = function() toggle("Post-its") end,
    }),
  }
  if postOpen then
    for _, w in ipairs(postits.rows(render)) do
      table.insert(postRows, w)
    end
  end
  table.insert(cards, card(postRows, sync))

  local tileOpen = expanded["Tiling"]
  row += 1
  stop("h-tile", 1, function() toggle("Tiling") end)
  local tileRows = {
    ui.button({
      key = "h-tile",
      selected = kbd.sel("h-tile"),
      text = "Tiling",
      glyph = tileOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "The monitor noctabox tile tiles windows on",
      onClick = function() toggle("Tiling") end,
    }),
  }
  if tileOpen then
    for _, w in ipairs(tiling.rows(render)) do
      table.insert(tileRows, w)
    end
  end
  table.insert(cards, card(tileRows, sync))

  if greeter.installed then
    local grOpen = expanded["Greeter"]
    row += 1
    stop("h-greeter", 1, function() toggle("Greeter") end)
    local grRows = {
      ui.button({
        key = "h-greeter",
        selected = kbd.sel("h-greeter"),
        text = "Greeter",
        glyph = grOpen and "chevron-down" or "chevron-right",
        variant = "outline",
        controlSize = "sm",
        contentAlign = "start",
        tooltip = "Login screen: clock, logo and button positions",
        onClick = function() toggle("Greeter") end,
      }),
    }
    if grOpen then
      for _, w in ipairs(greeter.rows(render, pinned)) do
        table.insert(grRows, w)
      end
    end
    table.insert(cards, card(grRows, sync))
  end

  local btnOpen = expanded["Bar buttons"]
  row += 1
  stop("h-btn", 1, function() toggle("Bar buttons") end)
  local btnRows = {
    ui.button({
      key = "h-btn",
      selected = kbd.sel("h-btn"),
      text = "Bar buttons",
      glyph = btnOpen and "chevron-down" or "chevron-right",
      variant = "outline",
      controlSize = "sm",
      contentAlign = "start",
      tooltip = "Tooltip and click actions of the buttons in the bar",
      onClick = function() toggle("Bar buttons") end,
    }),
  }
  if btnOpen then
    for _, b in ipairs(buttons) do
      row += 1
      local id = "bb-" .. b.name
      local isOpen = expanded[id]
      local function toggleOne()
        confirmRemove[b.name] = nil
        toggle(id)
      end
      stop(id, 1, toggleOne)
      local nameButton = ui.button({ key = id, selected = kbd.sel(id), text = b.name, glyph = isOpen and "point-filled" or "point", variant = "ghost", controlSize = "sm", contentAlign = "start", flexGrow = 1, onClick = toggleOne })
      if barSort then
        table.insert(btnRows, ui.row({ gap = 2, align = "center" }, {
          nameButton,
          ui.button({ key = "bu-" .. b.name, glyph = "arrow-up", variant = "ghost", controlSize = "sm", tooltip = "Move one place left in the bar", onClick = function() moveButton(b, "up") end }),
          ui.button({ key = "bd-" .. b.name, glyph = "arrow-down", variant = "ghost", controlSize = "sm", tooltip = "Move one place right in the bar", onClick = function() moveButton(b, "down") end }),
        }))
      else
        table.insert(btnRows, nameButton)
      end
      if isOpen then
        local d = draftOf(b.name)
        local lines = {}
        for _, f in ipairs(FIELDS) do
          local key = f[1]
          table.insert(lines, ui.label({ text = f[2], fontSize = 11, color = "on_surface_variant" }))
          table.insert(lines, ui.input({
            key = id .. key .. (version[b.name] or 0),
            value = d[key] ~= nil and d[key] or b[key],
            onChange = function(t) d[key] = t end,
          }))
        end
        local function save()
          saveButton(b)
        end
        local function reset()
          resetFields(b)
        end
        local function undo()
          undoFields(b)
        end
        row += 1
        local extra = {}
        if defaults[b.name] then
          stop("br-" .. b.name, 1, reset)
          table.insert(extra, ui.button({ key = "br-" .. b.name, selected = kbd.sel("br-" .. b.name), text = "Reset", glyph = "refresh", variant = "outline", controlSize = "sm", flexGrow = 1, tooltip = "Fill the fields with the values from config.toml; Save applies it", onClick = reset }))
        end
        if prev[b.name] then
          stop("bu-" .. b.name, 2, undo)
          table.insert(extra, ui.button({ key = "bu-" .. b.name, selected = kbd.sel("bu-" .. b.name), text = "Undo", glyph = "arrow-back-up", variant = "outline", controlSize = "sm", flexGrow = 1, tooltip = "Back to the fields before the last Reset or Undo; click again to switch back", onClick = undo }))
        end
        if #extra > 0 then
          table.insert(lines, ui.row({ gap = 4 }, extra))
        end
        row += 1
        stop("bs-" .. b.name, 1, save)
        table.insert(lines, ui.button({ key = "bs-" .. b.name, selected = kbd.sel("bs-" .. b.name), text = "Save", glyph = "check", variant = "primary", controlSize = "sm", tooltip = "Apply the fields to the bar now", onClick = save }))
        local armed = confirmRemove[b.name]
        local function remove()
          if confirmRemove[b.name] then
            confirmRemove[b.name] = nil
            removeButton(b)
          else
            armCount += 1
            local token = armCount
            confirmRemove[b.name] = token
            render()
            noctalia.runAsync({ "sleep", "7" }, function()
              if confirmRemove[b.name] == token then
                confirmRemove[b.name] = nil
                render()
              end
            end)
          end
        end
        row += 1
        stop("bx-" .. b.name, 1, remove)
        table.insert(lines, ui.button({ key = "bx-" .. b.name, selected = kbd.sel("bx-" .. b.name), text = armed and "Click again to remove" or "Remove", glyph = "trash", variant = armed and "destructive" or "outline", controlSize = "sm", tooltip = "Take this button out of the bar", onClick = remove }))
        table.insert(btnRows, ui.column({ fill = "surface", radius = 6, padding = 8, gap = 4 }, lines))
      end
    end
    local addOpen = expanded["bb-add"]
    row += 1
    local function toggleAdd()
      toggle("bb-add")
    end
    stop("bb-add", 1, toggleAdd)
    table.insert(btnRows, ui.row({ gap = 2, align = "center" }, {
      ui.button({ key = "bb-add", selected = kbd.sel("bb-add"), text = "+ Add button", glyph = addOpen and "point-filled" or "point", variant = "ghost", controlSize = "sm", contentAlign = "start", flexGrow = 1, tooltip = "Put a new button in the bar", onClick = toggleAdd }),
      ui.button({ key = "bb-sort", glyph = "arrows-sort", variant = barSort and "primary" or "ghost", controlSize = "sm", enabled = #buttons > 1 or barSort, tooltip = "Move the buttons in the bar", onClick = function() barSort = not barSort; render() end }),
    }))
    if addOpen then
      local function addIt()
        addButton()
      end
      local lines = {}
      local function field(label, key)
        table.insert(lines, ui.label({ text = label, fontSize = 11, color = "on_surface_variant" }))
        table.insert(lines, ui.input({
          key = "ba-" .. key .. newBtnVersion,
          value = newBtn[key],
          placeholder = EXAMPLE[key],
          onChange = function(t) newBtn[key] = t end,
        }))
      end
      field("Name (letters, digits, - and _)", "name")
      field("Icon (Tabler name)", "glyph")
      field("Tooltip", "tooltip")
      field("Left click", "left")
      field("Middle click", "middle")
      field("Right click", "right")
      row += 1
      stop("ba-add", 1, addIt)
      table.insert(lines, ui.button({ key = "ba-add", selected = kbd.sel("ba-add"), text = "Add to the bar", glyph = "plus", variant = "primary", controlSize = "sm", tooltip = "Create the button and put it at the end of the bar; move it with the sort button", onClick = addIt }))
      table.insert(btnRows, ui.column({ fill = "surface", radius = 6, padding = 8, gap = 4 }, lines))
    end
  end
  table.insert(cards, card(btnRows))

  for _, g in ipairs(order) do
    local closed = not expanded[g]
    row += 1
    stop("g-" .. g, 1, function() toggle(g) end)
    local rows = {
      ui.button({
        key = "g-" .. g,
        selected = kbd.sel("g-" .. g),
        text = g,
        glyph = closed and "chevron-right" or "chevron-down",
        variant = "outline",
        controlSize = "sm",
        contentAlign = "start",
        onClick = function() toggle(g) end,
      }),
    }
    if not closed then
      groups[g] = groups[g] or {}
      for _, e in ipairs(groups[g]) do
        if e.state == "ok" then
          table.insert(rows, entryRow(e))
        end
      end
      for _, e in ipairs(groups[g]) do
        if e.state ~= "ok" then
          table.insert(rows, entryRow(e))
        end
      end
    end
    if g == "Custom" and not closed and not pinned then
      row += 1
      local function files()
        show(noctalia.getenv("HOME") .. "/.config")
      end
      local function paste()
        pastePath(false)
      end
      stop("c-files", 1, files)
      stop("c-paste", 2, paste)
      stop("c-add", 3, addCustom)
      table.insert(rows, ui.column({ fill = "surface", radius = 6, padding = 8, gap = 4 }, {
        ui.label({ text = "Add a file", fontSize = 12 }),
        ui.label({ text = "Name (optional)", fontSize = 11, color = "on_surface_variant" }),
        ui.input({ key = "newName", value = newName, onChange = function(t) newName = t end }),
        ui.label({ text = "Path (~ allowed)", fontSize = 11, color = "on_surface_variant" }),
        ui.input({ key = "newPath", value = newPath, onChange = function(t) newPath = t end }),
        ui.label({ text = "Comment (optional, shown instead of the file name)", fontSize = 11, color = "on_surface_variant" }),
        ui.input({ key = "newNote" .. noteNonce, value = newNote, onChange = function(t) newNote = t end }),
        ui.row({ gap = 4 }, {
          ui.button({ key = "c-files", selected = kbd.sel("c-files"), text = "Files", glyph = "folder-open", variant = "ghost", controlSize = "sm", flexGrow = 1, tooltip = "Open the file manager, select a file, press Ctrl+C", onClick = files }),
          ui.button({ key = "c-paste", selected = kbd.sel("c-paste"), text = "Paste", glyph = "clipboard", variant = "ghost", controlSize = "sm", flexGrow = 1, tooltip = "Use the copied file", onClick = paste }),
          ui.button({ key = "c-add", selected = kbd.sel("c-add"), text = "Add", glyph = "plus", variant = "primary", controlSize = "sm", flexGrow = 1, onClick = addCustom }),
        }),
      }))
    end
    -- The pinned window adds the copied file at once; the comment field is optional.
    if g == "Custom" and not closed and pinned then
      row += 1
      local function files()
        show(noctalia.getenv("HOME") .. "/.config")
      end
      local function addCopied()
        pastePath(true)
      end
      stop("c-files", 1, files)
      stop("c-copied", 2, addCopied)
      table.insert(rows, ui.input({ key = "newNote" .. noteNonce, value = newNote, placeholder = "comment (optional)", controlSize = "sm", frameVisible = true, onChange = function(t) newNote = t end }))
      table.insert(rows, ui.row({ gap = 4 }, {
        ui.button({ key = "c-files", selected = kbd.sel("c-files"), text = "Files", glyph = "folder-open", variant = "ghost", controlSize = "sm", flexGrow = 1, tooltip = "Open the file manager, select a file, press Ctrl+C", onClick = files }),
        ui.button({ key = "c-copied", selected = kbd.sel("c-copied"), text = "Add copied", glyph = "plus", variant = "primary", controlSize = "sm", flexGrow = 1, tooltip = "Add the file you copied in the file manager", onClick = addCopied }),
      }))
    end
    table.insert(cards, card(rows))
  end

  local list = ui.scroll({ gap = 8, flexGrow = 1, key = "list", revealKey = kbd.reveal() }, cards)
  if pinned then
    pinSide.render(pinned, ui.column({ gap = 8, padding = 10, flexGrow = 1 }, { title, bar, list }))
  else
    panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 8, padding = 12, height = 552 }, { title, bar, list }))
  end
end

-- alt+s drops the cursor so the Add form's fields can be clicked and typed in.
local function handleKey(chord)
  if chord == "alt+s" then
    kbd.clear()
    render()
  elseif kbd.key(chord) == "moved" then
    render()
  end
end

local function start()
  editUid = nil
  loadExpanded()
  logoArmed = false
  render()
  refresh()
  loadLogo()
  loadViewer()
  loadIdle()
  lockscreen.load(render)
  solidpanels.sync(render)
end

-- An open window follows a bar switch: the Solid panels card comes and goes with the transparent bar.
local function tick()
  if solidpanels.changed() or widgetradius.changed() then
    render()
  end
end

return start, handleKey, tick
end
