--!nonstrict
-- Noctalia Greeter card: choices go to greeter.conf, Apply writes them to greeter.toml with pkexec. Only shown when greetd is the active login manager.
local M = {}

local CONF = (noctalia.getenv("HOME") or "") .. "/.config/mabox-noctalia-ce/greeter.conf"

local FIELDS = {
  { id = "clock.position", text = "Clock position", default = "above-panel", tip = "Where the clock sits on the login screen",
    list = { "above-panel", "top-left", "top-center", "top-right", "bottom-left", "bottom-center", "bottom-right" } },
  { id = "appearance.power_buttons_position", text = "Power buttons", default = "bottom-right", tip = "Where the shutdown and reboot buttons sit",
    list = { "bottom-right", "bottom-left", "top-left", "top-right", "hidden" } },
  { id = "appearance.scheme_selector_position", text = "Scheme picker", default = "top-right", tip = "Where the colour scheme picker sits",
    list = { "top-right", "top-left", "bottom-left", "bottom-right", "hidden" } },
  { id = "appearance.wallpaper.fill_mode", text = "Wallpaper fit", default = "crop", tip = "How the wallpaper fills the screen",
    list = { "crop", "fit", "center", "stretch", "repeat", "span" } },
}
local TOGGLES = {
  { id = "clock.enabled", text = "Clock", default = true, tip = "Show the clock on the login screen" },
  { id = "appearance.hide_logo", text = "Hide logo", default = false, tip = "Hide the Noctalia logo on the login screen" },
}

M.installed = false
local vals = {}
local outputs = {}
local probed = false

local function load()
  vals = {}
  for l in string.gmatch(noctalia.readFile(CONF) or "", "[^\n]+") do
    local k, v = string.match(l, "^%s*([%w_.]+)%s*=%s*(.-)%s*$")
    if k then
      vals[k] = v
    end
  end
end

local function save()
  local out = {}
  for k, v in pairs(vals) do
    table.insert(out, k .. " = " .. v)
  end
  table.sort(out)
  noctalia.mkdirAll(string.match(CONF, "^(.*)/[^/]*$"))
  noctalia.writeFile(CONF, table.concat(out, "\n") .. "\n")
end

local function set(k, v)
  load()
  vals[k] = v
  save()
end

function M.probe(render)
  load()
  probed = false
  outputs = {}
  noctalia.runAsync({ "sh", "-c", "test -d /var/lib/noctalia-greeter && readlink -f /etc/systemd/system/display-manager.service | grep -q greetd && command -v mb-greeter" }, function(result)
    M.installed = (result.stdout or "") ~= ""
    render()
  end)
end

local function choice(f)
  local v = vals[f.id]
  return v and string.match(v, '^"(.*)"$') or f.default
end

local function step(f, d)
  local cur = choice(f)
  local at = 1
  for i, n in ipairs(f.list) do
    if n == cur then
      at = i
    end
  end
  set(f.id, '"' .. f.list[(at - 1 + d) % #f.list + 1] .. '"')
end

local function on(t)
  local v = vals[t.id]
  if v == nil then
    return t.default
  end
  return v == "true"
end

-- Runs detached (runAsync with a callback is killed after a while), so the shell writes the choice itself.
local PICK = [[p=$(yad --file --center --width=1000 --height=650 --title="Greeter wallpaper" --file-filter="Images | *.jpg *.jpeg *.png *.webp *.jxl *.avif" --separator="\n" --filename="$HOME/Pictures/")
case $p in
  "") ;;
  *[\"\\]*) notify-send Greeter "Pick an image without quotes or backslashes in its path" ;;
  *) mkdir -p "${1%/*}"
     { grep -v '^wallpaper\.file ' "$1" 2>/dev/null; printf 'wallpaper.file = "%s"\n' "$p"; } > "$1.tmp" && mv "$1.tmp" "$1" ;;
esac]]
local SYNC = [[if out=$(noctalia msg greeter-sync 2>&1); then
  notify-send Greeter "Synced wallpaper, colours and monitor layout"
else
  notify-send Greeter "Sync failed: $(printf '%s' "$out" | tail -n 1)"
fi]]

local function wallpaper()
  local v = vals["wallpaper.file"]
  if not v or v == "unset" then
    return v == "unset" and "Synced wallpaper" or "Wallpaper unchanged"
  end
  return string.match(v, '([^/]*)"?$'):gsub('"$', "")
end

local function waitPicker(render)
  noctalia.runAsync({ "sh", "-c", "sleep 2; pgrep -f 'Greeter wallpape[r]' >/dev/null && echo busy" }, function(r)
    if string.find(r.stdout or "", "busy", 1, true) then
      waitPicker(render)
    else
      render()
    end
  end)
end

local function pickWallpaper(render, pinned)
  if pinned then
    noctalia.runAsync({ "setsid", "-f", "sh", "-c", PICK, "sh", CONF })
    waitPicker(render)
  else
    noctalia.runAsync({ "setsid", "-f", "sh", "-c", PICK .. "\nnoctalia msg panel-close; noctalia msg panel-open mabox/configs:main", "sh", CONF })
  end
end

local function monitor()
  local v = vals["output.name"]
  return v and string.match(v, '^"(.*)"$') or ""
end

local function stepMonitor(d)
  local list = { "" }
  local cur = monitor()
  local seen = cur == ""
  for _, o in ipairs(outputs) do
    table.insert(list, o)
    seen = seen or o == cur
  end
  if not seen then
    table.insert(list, cur)
  end
  local at = 1
  for i, n in ipairs(list) do
    if n == cur then
      at = i
    end
  end
  local new = list[(at - 1 + d) % #list + 1]
  set("output.name", new == "" and "unset" or ('"' .. new .. '"'))
end

-- The password prompt closes the panel, so Apply runs detached and the shell sends the notification.
local APPLY = [[if out=$(mb-greeter apply 2>&1); then
  notify-send Greeter "${out:-greeter.toml updated, applies at the next login}"
else
  notify-send Greeter "Apply failed: $(printf '%s' "$out" | tail -n 1)"
fi]]

local function apply()
  noctalia.runAsync({ "setsid", "-f", "sh", "-c", APPLY })
end

function M.rows(render, pinned)
  load()
  if not probed then
    probed = true
    noctalia.runAsync({ "sh", "-c", "wlr-randr 2>/dev/null | sed -n 's/^\\([^ ][^ ]*\\) .*/\\1/p'" }, function(result)
      for l in string.gmatch(result.stdout or "", "[^\n]+") do
        table.insert(outputs, l)
      end
      render()
    end)
  end
  local rows = {}
  for _, t in ipairs(TOGGLES) do
    table.insert(rows, ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = t.text, flexGrow = 1, tooltip = t.tip }),
      ui.toggle({ key = "grt-" .. t.id, checked = on(t), onChange = function(v)
        set(t.id, (v == true or v == "true") and "true" or "false")
        render()
      end }),
    }))
  end
  for _, f in ipairs(FIELDS) do
    table.insert(rows, ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = f.text, flexGrow = 1, tooltip = f.tip }),
      ui.button({ key = "grl-" .. f.id, glyph = "chevron-left", variant = "ghost", controlSize = "sm", onClick = function() step(f, -1) render() end }),
      ui.label({ text = choice(f), width = 110, fontWeight = "bold", color = "primary" }),
      ui.button({ key = "grm-" .. f.id, glyph = "chevron-right", variant = "ghost", controlSize = "sm", onClick = function() step(f, 1) render() end }),
    }))
  end
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = wallpaper(), flexGrow = 1, maxLines = 1, fontWeight = "bold", color = "primary", tooltip = "Image for the login screen, copied to the greeter folder on Apply (AVIF becomes PNG). Synced: follow Noctalia, Apply again after changing an AVIF wallpaper" }),
    ui.button({ key = "gr-wp-pick", glyph = "photo", variant = "ghost", controlSize = "sm", tooltip = "Choose an image", onClick = function() pickWallpaper(render, pinned) end }),
    ui.button({ key = "gr-wp-sync", glyph = "x", variant = "ghost", controlSize = "sm", tooltip = "Follow the Noctalia wallpaper again (Apply, then Sync)", onClick = function() set("wallpaper.file", "unset") render() end }),
  }))
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = "Sync with Noctalia", flexGrow = 1, tooltip = "Copy the current wallpaper, colours and monitor layout to the login screen (noctalia msg greeter-sync)" }),
    ui.button({ key = "gr-sync", glyph = "refresh", variant = "ghost", controlSize = "sm", tooltip = "Sync now", onClick = function() noctalia.runAsync({ "setsid", "-f", "sh", "-c", SYNC }) end }),
  }))
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = "Monitor", flexGrow = 1, tooltip = "Show the login screen on one monitor only. Auto: the greeter decides. Applies after a restart of greetd" }),
    ui.button({ key = "grl-mon", glyph = "chevron-left", variant = "ghost", controlSize = "sm", onClick = function() stepMonitor(-1) render() end }),
    ui.label({ text = monitor() == "" and "Auto" or monitor(), width = 110, fontWeight = "bold", color = "primary" }),
    ui.button({ key = "grm-mon", glyph = "chevron-right", variant = "ghost", controlSize = "sm", onClick = function() stepMonitor(1) render() end }),
  }))
  table.insert(rows, ui.row({ gap = 8, align = "center" }, {
    ui.label({ text = "Apply", flexGrow = 1, tooltip = "Write the choices to /var/lib/noctalia-greeter/greeter.toml (asks for your password)" }),
    ui.button({ key = "gr-apply", glyph = "check", variant = "ghost", controlSize = "sm", tooltip = "Write greeter.toml", onClick = apply }),
  }))
  return rows
end

return M
