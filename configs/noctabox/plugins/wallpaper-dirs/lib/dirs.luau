--!nonstrict
-- Saved wallpaper folders, one absolute path per line in the plugin data dir.
local M = {}

local function file()
  return noctalia.pluginDataDir() .. "/dirs"
end

function M.load()
  local out = {}
  for line in string.gmatch(noctalia.readFile(file()) or "", "[^\n]+") do
    table.insert(out, line)
  end
  return out
end

function M.save(list)
  noctalia.mkdirAll(noctalia.pluginDataDir())
  return noctalia.writeFile(file(), table.concat(list, "\n") .. "\n")
end

function M.name(path)
  return string.match(path, "([^/]+)/*$") or path
end

-- noctabox wallpaper-dir checks the folder and notifies; it exits non-zero when nothing is set.
function M.apply(path, cb)
  noctalia.runAsync({ "noctabox", "wallpaper-dir", path }, function(r)
    if cb then
      cb(r)
    end
  end)
end

-- Runs detached (setsid) so the dialog survives the panel closing; adds the pick to the list and reopens the panel.
local BROWSE = [[p=$(yad --file --directory --center --width=1000 --height=650 --title="Wallpaper folder" --filename="$1/")
[ -n "$p" ] || [ "$3" = panel ] || exit 0
if [ -n "$p" ]; then
  p=$(readlink -f "$p")
  grep -qxF -- "$p" "$2" 2>/dev/null || echo "$p" >> "$2"
fi
noctalia msg panel-close; noctalia msg panel-open noctabox/wallpaper-dirs:dirs]]

function M.browse(start, fromPanel)
  noctalia.mkdirAll(noctalia.pluginDataDir())
  noctalia.runAsync({ "setsid", "-f", "sh", "-c", BROWSE, "sh", start, file(), fromPanel and "panel" or "" })
end

-- Raw value of key in [section] of Noctalia's state file: no process, so it cannot fail when many config-get calls run at once.
-- The header is found with a plain find: a loop or pattern over the whole file costs most of a callback's 25 ms.
local function stateValue(section, key)
  local base = noctalia.getenv("XDG_STATE_HOME")
  if not base or base == "" then
    base = noctalia.getenv("HOME") .. "/.local/state"
  end
  local body = "\n" .. (noctalia.readFile(base .. "/noctabox/noctalia/settings.toml") or "") .. "\n"
  local header = "[" .. section .. "]\n"
  local s, e = string.find(body, header, 1, true)
  while s and not string.match(string.sub(body, math.max(1, s - 16), s - 1), "\n[ \t]*$") do
    s, e = string.find(body, header, e, true)
  end
  if not s then
    return nil
  end
  local block = string.sub(body, e, string.find(body, "\n[ \t]*%[", e) or #body)
  return string.match(block, "\n[ \t]*" .. key .. "[ \t]*=[ \t]*([^\n]-)[ \t]*\n")
end

-- Noctalia's global text size.
function M.uiScale()
  return math.max(0.5, math.min(2.0, tonumber(stateValue("accessibility", "ui_scale")) or 1.0))
end

-- The folder in use.
function M.currentSync()
  local v = stateValue("wallpaper", "directory") or ""
  return string.match(v, '^"(.-)"') or string.match(v, "^'(.-)'") or ""
end

-- config-get prints the value single-quoted.
function M.current(cb)
  noctalia.runAsync({ "noctalia", "msg", "config-get", "wallpaper.directory" }, function(r)
    cb(r.exitCode == 0 and string.match(r.stdout or "", "^%s*'(/.-)'%s*$") or "")
  end)
end

-- Slideshow setting from the state file (nil when not set there).
function M.autoSync(key)
  local v = stateValue("wallpaper.automation", key)
  return v and string.match(v, "^[\"']?([%w_]*)") or nil
end

function M.intervalSync()
  local v = tonumber(M.autoSync("interval_seconds"))
  return v and math.max(1, math.floor(v / 60 + 0.5)) or nil
end

-- Slideshow interval in minutes; the config stores seconds.
function M.interval(cb)
  noctalia.runAsync({ "noctalia", "msg", "config-get", "wallpaper.automation.interval_seconds" }, function(r)
    local secs = tonumber(string.match(r.stdout or "", "%d+"))
    cb(r.exitCode == 0 and secs and math.max(1, math.floor(secs / 60 + 0.5)) or nil)
  end)
end

function M.setInterval(minutes, cb)
  noctalia.runAsync({ "noctalia", "msg", "config-set", "wallpaper.automation.interval_seconds", tostring(minutes * 60) }, function(r)
    cb(r.exitCode == 0)
  end)
end

-- Fallback when the state file has no value yet (config.toml or built-in default); config-get prints strings single-quoted.
function M.getAuto(key, cb)
  noctalia.runAsync({ "noctalia", "msg", "config-get", "wallpaper.automation." .. key }, function(r)
    cb(r.exitCode == 0 and string.match(r.stdout or "", "^%s*'?([%w_]+)'?%s*$") or nil)
  end)
end

function M.setAuto(key, value, cb)
  noctalia.runAsync({ "noctalia", "msg", "config-set", "wallpaper.automation." .. key, value }, function(r)
    cb(r.exitCode == 0)
  end)
end

-- Generic wallpaper.* keys (transition settings).
function M.get(key, cb)
  noctalia.runAsync({ "noctalia", "msg", "config-get", "wallpaper." .. key }, function(r)
    cb(r.exitCode == 0 and noctalia.string.trim(r.stdout or "") or nil)
  end)
end

function M.set(key, value, cb)
  noctalia.runAsync({ "noctalia", "msg", "config-set", "wallpaper." .. key, value }, function(r)
    cb(r.exitCode == 0)
  end)
end

return M
