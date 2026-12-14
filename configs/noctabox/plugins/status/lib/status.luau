--!nonstrict
-- Status: own probes, one at a time through runAsync; cleanup rows run in a terminal.
-- Settings follow noctabox-status-ce and live in <plugin data dir>/settings.

local pinSide = require("./side.luau")
local kbd = require("./kbd.luau")
local logo = require("./celogo.luau")
local hotkey = require("./hotkey.luau")
local solid = require("./solid.luau")

return function(pinned)
local REFRESH = 30
local MIB = 1048576

local DEFAULTS = {
  big_pkgs = "10",
  disk_limit = "90",
  dir_size_monitor = "y",
  dynamic_menu = "y",
  cache_days = "30",
  thumb_days = "14",
  cache_ignore = "borg betterlockscreen mozilla firefox floorp waterfox firedragon zen chromium google-chrome BraveSoftware vivaldi librewolf paru yay pamac noctabox jgmenu noctabox-status-ce fontconfig",
  warn = "#ff9800",
}
local WARN_COLORS = {
  { name = "red", hex = "#bd1e24" },
  { name = "pink", hex = "#e91e63" },
  { name = "red-orange", hex = "#ff5722" },
  { name = "orange", hex = "#ff9800" },
  { name = "yellow", hex = "#f6c700" },
}

local S = {}
for k, v in pairs(DEFAULTS) do
  S[k] = v
end

-- Shell snippet for the terminal: show size and dry run, ask, run, show size again.
local TERM_SCRIPT = [[
printf '\033[1m%s\033[0m\n\n' "$1"
[ -n "$2" ] && { echo 'Size now:'; sh -c "$2"; echo; }
[ -n "$3" ] && { echo 'Dry run:'; sh -c "$3"; echo; }
printf 'Will run: %s\nContinue? [y/N] ' "$4"
read -r a
case $a in
  y|Y) sh -c "$4"; [ -n "$2" ] && { echo; echo 'Size after:'; sh -c "$2"; } ;;
  *) echo Cancelled ;;
esac
printf '\nPress Enter to close '
read -r _
]]

local data = {}
local queue = {}
local running = false
local again = false
local fullNext = false
local lastRun = 0
local ticks = 0
local view = "main"
local dirty = false
local expanded = nil
local render

-- Keyboard cursor. Row 1 is the top bar.
local kr = 1
local TOP_IDS = { ["t-view"] = true, ["t-refresh"] = true, ["t-swap"] = true, ["t-pin"] = true }
local function nextRow()
  kr += 1
  return kr
end
local function stop(id, row, col, action)
  kbd.stop(id, row, col, action)
end
-- Cursor marker: a thick frame; border props are always sent (retained widgets).
local function ring(id, child, props)
  props = props or {}
  props.key = "k-" .. id
  props.align = "stretch"
  props.padding = 3
  props.radius = 8
  props.border = "on_surface"
  props.borderWidth = kbd.sel(id) and 3 or 0
  return ui.column(props, { child })
end

local function trim(s)
  return (string.gsub(string.gsub(s, "^%s+", ""), "%s+$", ""))
end

local function human(bytes)
  local units = { "B", "K", "M", "G", "T" }
  local i = 1
  local v = bytes
  while v >= 1024 and i < #units do
    v = v / 1024
    i += 1
  end
  return i == 1 and `{math.floor(v)}B` or string.format("%.1f%s", v, units[i])
end

local function lines(text)
  local out = {}
  for l in string.gmatch(text or "", "[^\n]+") do
    table.insert(out, l)
  end
  return out
end

local function num(text)
  return tonumber(trim(text or "")) or 0
end

-- Settings

local function settingsPath()
  local dir = noctalia.pluginDataDir()
  return dir and dir .. "/settings" or nil
end

local loaded = nil -- the file as last read; the status menu writes it too

local function loadSettings()
  local path = settingsPath()
  local raw = path and noctalia.readFile(path)
  loaded = raw
  for l in string.gmatch(raw or "", "[^\n]+") do
    local k, v = string.match(l, "^(%w_*[%w_]*)=(.*)$")
    local numeric = k == "big_pkgs" or k == "disk_limit" or k == "cache_days" or k == "thumb_days"
    local valid = not numeric or string.match(v, "^%d+$")
    if k and DEFAULTS[k] and valid then
      S[k] = v
    end
  end
end

local function setSetting(k, v)
  loadSettings()
  S[k] = v
  dirty = true
  local dir = noctalia.pluginDataDir()
  if not dir then
    return
  end
  noctalia.mkdirAll(dir)
  local out = {}
  for key in pairs(DEFAULTS) do
    table.insert(out, key .. "=" .. S[key])
  end
  table.sort(out)
  noctalia.writeFile(settingsPath(), table.concat(out, "\n") .. "\n")
end

-- Probes

local function ignoreArgs()
  local args = ""
  for name in string.gmatch(S.cache_ignore, "[%w%._%-]+") do
    args = args .. " ! -name '" .. name .. "'"
  end
  return args
end

-- Files in ~/.cache untouched for N days, skipping the top-level names on the ignore list.
local function staleFind(tail)
  return `find ~/.cache -mindepth 1 -maxdepth 1{ignoreArgs()} -exec find \{\} -type f -atime +{S.cache_days} {tail} \;`
end

local SUM = "awk '{t+=$1} END{print t+0}'"

local function probes()
  local list = {
    { key = "tools", cmd = "for t in paru yay pamac docker flatpak snap go npm cargo-cache pip yarn pnpm pacdiff meld expac; do command -v $t >/dev/null && echo $t; done" },
    { key = "sys", cmd = 'echo "$(lsb_release -rs 2>/dev/null) $(lsb_release -cs 2>/dev/null)"; uname -r; pacman -Qq | wc -l; stat -c %W /; pacman -Q noctabox 2>/dev/null | awk \'{sub(/-[^-]+$/,"",$2); print $2}\'' },
    { key = "disc", fast = true, cmd = "df -h --output=source,size,used,pcent,target | awk 'NR>1 && $1 ~ /^\\/dev\\// && $1 !~ /loop/ && $5 !~ /^\\/(boot|run)/ && $5 !~ /^\\/run\\/media/ && !seen[$1]++'" },
  }
  if tonumber(S.big_pkgs) > 0 then
    table.insert(list, { key = "big", cmd = `command -v expac >/dev/null && expac -H M '%n %m' | sort -rhk2 | head -n {S.big_pkgs}` })
  end
  if S.dir_size_monitor == "y" then
    local more = {
      { key = "journal", cmd = "journalctl --disk-usage 2>/dev/null" },
      { key = "pk3", cmd = "paccache -dk3 2>/dev/null" },
      { key = "pk1", cmd = "paccache -dk1 2>/dev/null" },
      { key = "pun", cmd = "paccache -duk0 2>/dev/null" },
      { key = "orphans", cmd = "pacman -Qdtq 2>/dev/null" },
      { key = "sizes", cmd = "du -sb -- /var/cache/pacman/pkg ~/.cache/paru ~/.cache/yay /var/tmp/pamac-build-$USER ~/.cache/thumbnails ~/.local/share/Trash 2>/dev/null" },
      { key = "home", cmd = "du -sb -- ~/.cache 2>/dev/null" },
      { key = "stale", cmd = staleFind("-printf '%s\\n'") .. " | " .. SUM },
      { key = "downloads", cmd = 'du -sb -- "$(xdg-user-dir DOWNLOAD)" 2>/dev/null' },
      { key = "docker", cmd = "command -v docker >/dev/null && timeout 3 docker info >/dev/null 2>&1 && { docker ps -aq -f status=exited -f status=created; docker images -qf dangling=true; } | wc -l" },
      { key = "flatpak", cmd = "command -v flatpak >/dev/null && flatpak uninstall --unused --assumeno 2>&1 | grep -cE '^ *[0-9]+\\.'" },
      { key = "snap", cmd = "command -v snap >/dev/null && timeout 3 snap list --all 2>/dev/null | grep -c disabled" },
      { key = "pacdiff", cmd = "find /etc -name '*.pacnew' -o -name '*.pacsave' 2>/dev/null | wc -l" },
    }
    for _, p in ipairs(more) do
      table.insert(list, p)
    end
  end
  return list
end

local function runNext()
  local probe = table.remove(queue, 1)
  if not probe then
    running = false
    if again then
      again = false
      lastRun = ticks
      queue = probes()
      running = true
      runNext()
      return
    end
    render()
    return
  end
  noctalia.runAsync({ "timeout", "30", "sh", "-c", probe.cmd }, function(result)
    data[probe.key] = result.stdout or ""
    render()
    runNext()
  end)
end

-- fastOnly: the periodic refresh only rereads the disc usage.
local function refresh(fastOnly)
  if running then
    again = again or not fastOnly
    return
  end
  running = true
  lastRun = ticks
  queue = {}
  for _, p in ipairs(probes()) do
    if p.fast or not fastOnly then
      table.insert(queue, p)
    end
  end
  runNext()
end

local function has(tool)
  return string.find("\n" .. (data.tools or "") .. "\n", "\n" .. tool .. "\n", 1, true) ~= nil
end

local function sizeMap()
  local map = {}
  for _, l in ipairs(lines(data.sizes)) do
    local bytes, path = string.match(l, "^(%d+)%s+(.+)$")
    if bytes then
      map[path] = tonumber(bytes)
    end
  end
  return map
end

-- setsid: the dropdown closing when the terminal takes focus would otherwise kill it.
local FIND_TERM = [[
script=$1; shift
for t in "${TERMINAL:-}" foot kitty alacritty terminator xfce4-terminal xterm; do
  [ -n "$t" ] && command -v "$t" >/dev/null && break
done
case $t in terminator|xfce4-terminal) f=-x ;; *) f=-e ;; esac
exec setsid -f "$t" "$f" sh -c "$script" sh "$@"
]]

local function runTerminal(title, size, dry, run)
  noctalia.runAsync({ "sh", "-c", FIND_TERM, "sh", TERM_SCRIPT, title, size, dry, run })
  fullNext = true
  if not pinned then
    panel.close()
  end
end

local function openDir(path)
  noctalia.runAsync({ "xdg-open", path })
  if not pinned then
    panel.close()
  end
end

-- Rows

local function warnColor()
  return S.warn
end

local zebraN = 0

local function row(label, value, onClick, warn)
  local vlabel = ui.label({ text = value, color = warn and warnColor() or "on_surface_variant" })
  if onClick then
    zebraN += 1
    local zebra = zebraN % 2 == 0 and "on_surface/0.08" or "on_surface/0"
    local id = "r-" .. label
    stop(id, nextRow(), 1, onClick)
    return ui.row({ gap = 6, align = "center", radius = 6, fill = zebra }, {
      ring(id, ui.button({ text = label, variant = "ghost", controlSize = "sm", contentAlign = "start", flexGrow = 1, onClick = onClick }), { flexGrow = 1 }),
      vlabel,
    })
  end
  return ui.row({ gap = 6, align = "center", padding = 4 }, {
    ui.label({ text = label, flexGrow = 1 }),
    vlabel,
  })
end

local function heading(text)
  zebraN = 0
  return ui.label({ text = string.upper(text), fontSize = 11, color = "primary" })
end

local function systemRows(rows)
  zebraN = 0
  local l = lines(data.sys)
  if #l < 4 then
    return
  end
  table.insert(rows, heading("System"))
  table.insert(rows, row("Release", trim(l[1])))
  if l[5] and trim(l[5]) ~= "" then
    table.insert(rows, row("noctabox CE", trim(l[5])))
  end
  table.insert(rows, row("Kernel", trim(l[2])))
  table.insert(rows, row("Packages", trim(l[3])))
  local born = tonumber(l[4])
  if born and born > 0 then
    table.insert(rows, row("Installed", `{math.floor((os.time() - born) / 86400)} days ago`))
  end
end

local function bigRows(rows)
  zebraN = 0
  local l = lines(data.big)
  if #l == 0 or tonumber(S.big_pkgs) == 0 then
    return
  end
  table.insert(rows, heading(`{S.big_pkgs} biggest packages`))
  for _, line in ipairs(l) do
    local name, size = string.match(line, "^(%S+)%s+(.+)$")
    if name then
      table.insert(rows, row(name, size))
    end
  end
end

local function discRows(rows)
  zebraN = 0
  local limit = tonumber(S.disk_limit)
  local l = lines(data.disc)
  if limit == 0 or #l == 0 then
    return
  end
  table.insert(rows, heading("Discs"))
  for _, line in ipairs(l) do
    local _, size, used, pct, mount = string.match(line, "^(%S+)%s+(%S+)%s+(%S+)%s+(%d+)%%%s+(.+)$")
    if mount then
      table.insert(rows, row(mount, `{used} / {size}  {pct}%`, function() openDir(mount) end, tonumber(pct) >= limit))
    end
  end
end

local function cleanRows(rows)
  zebraN = 0
  if S.dir_size_monitor ~= "y" then
    return
  end
  local dyn = S.dynamic_menu == "y"
  local sizes = sizeMap()
  local home = noctalia.getenv("HOME")
  local function size(path)
    return sizes[(string.gsub(path, "^~", home))] or 0
  end
  local list = {}

  -- opts: { label, run, dry, size, bad }; one option runs on click, several unfold under the row.
  local function add(id, label, value, title, opts, warn)
    local function go(o)
      if o.open then
        noctalia.runAsync(o.open)
        return
      end
      runTerminal(o.title or title, o.size or "", o.dry or "", o.run)
    end
    if #opts == 1 then
      table.insert(list, row(label, value, function() go(opts[1]) end, warn))
      return
    end
    table.insert(list, row(label, value, function()
      expanded = expanded ~= id and id or nil
      render()
    end, warn))
    if expanded == id then
      local buttons = {}
      for _, o in ipairs(opts) do
        local oid = "o-" .. id .. o.label
        stop(oid, nextRow(), 1, function() go(o) end)
        table.insert(buttons, ring(oid, ui.button({ text = (o.bad and "! " or "") .. o.label, variant = "ghost", controlSize = "sm", contentAlign = "start", onClick = function() go(o) end })))
      end
      table.insert(list, ui.column({ fill = "surface", radius = 6, padding = 4, gap = 0 }, buttons))
    end
  end

  local function saved(key)
    return string.match(data[key] or "", "disk space saved: ([^)]+)")
  end

  local journal = string.match(data.journal or "", "take up (%S+)")
  if journal then
    local function vac(label, flag)
      return { label = label, size = "journalctl --disk-usage", run = "sudo journalctl " .. flag }
    end
    add("journal", "Logs", journal, "Vacuum the journal", {
      vac("Keep 1 day", "--vacuum-time=1d"), vac("Keep 7 days", "--vacuum-time=7d"),
      vac("Keep 200M", "--vacuum-size=200M"), vac("Keep 500M", "--vacuum-size=500M"),
    })
  end

  local pkgs = size("/var/cache/pacman/pkg")
  if pkgs > 0 and (not dyn or saved("pk3") or saved("pk1") or saved("pun")) then
    local sz = "du -sh /var/cache/pacman/pkg"
    local function pc(label, key, flag)
      local s = saved(key)
      return { label = label .. (s and `  ({s})` or ""), size = sz, dry = "paccache -d" .. flag, run = "sudo paccache -r" .. flag }
    end
    add("paccache", "Pacman cache", human(pkgs), "Clean the pacman cache", {
      pc("Keep 3 versions", "pk3", "k3"), pc("Keep 1 version", "pk1", "k1"), pc("Uninstalled packages", "pun", "uk0"),
      { label = "Remove everything", bad = true, size = sz, run = "sudo pacman -Scc" },
    })
  end

  local orphans = #lines(data.orphans)
  if orphans > 0 or not dyn then
    local function rm(label, flags, bad)
      return { label = label, bad = bad, dry = "pacman -Qi $(pacman -Qdtq) | grep -E '^(Name|Installed Size)'", run = "sudo pacman " .. flags .. " $(pacman -Qdtq)" }
    end
    if orphans == 0 then
      table.insert(list, row("Orphans", "none"))
    else
      add("orphans", "Orphans", `{orphans} pkgs`, "Remove orphaned packages", {
        rm("Remove, keep configs", "-R"), rm("Remove with dependencies", "-Rs"), rm("Remove with dependencies and configs", "-Rns", true),
      })
    end
  end

  local aurOpts = {}
  local aurDirs = { "~/.cache/paru", "~/.cache/yay", "/var/tmp/pamac-build-$USER" }
  if has("paru") then table.insert(aurOpts, { label = "Clean with paru", run = "paru -Sc --aur" }) end
  if has("yay") then table.insert(aurOpts, { label = "Clean with yay", run = "yay -Sc --aur", dry = "echo 'After you confirm, yay asks two more questions (Enter = yes):'; echo '1. Remove all other AUR packages from cache? Packages you do not have installed.'; echo '2. Remove ALL untracked AUR files? Build leftovers of installed packages.'; echo 'n on both removes nothing. Installed packages stay either way.'; echo 'The next update of a package downloads its source again.'" }) end
  if has("pamac") then table.insert(aurOpts, { label = "Clean with pamac", run = "pamac clean -b" }) end
  if #aurOpts > 0 then
    local aur = size("~/.cache/paru") + size("~/.cache/yay") + (sizes["/var/tmp/pamac-build-" .. (noctalia.getenv("USER") or "")] or 0)
    if not dyn or aur > 0 then
      for _, o in ipairs(aurOpts) do
        o.size = "du -shc " .. table.concat(aurDirs, " ") .. " 2>/dev/null"
        o.dry = o.dry or "echo 'Installed packages stay. Only the AUR build cache is removed.'; echo 'The next update of a package downloads its source again.'"
      end
      add("aur", "AUR cache", human(aur), "Clean the AUR build cache", aurOpts)
    end
  end

  local stale = num(data.stale)
  local thumbs = size("~/.cache/thumbnails")
  if not dyn or stale > 0 or thumbs > 0 then
    local thumbFind = `find ~/.cache/thumbnails -type f -atime +{S.thumb_days}`
    add("cache", "Thumbnails / cache", human(stale), "Clean ~/.cache", {
      { label = `Thumbnails older than {S.thumb_days} days`, size = "du -sh ~/.cache/thumbnails", dry = thumbFind .. " | head -20", run = thumbFind .. " -delete" },
      { label = `All thumbnails ({human(thumbs)})`, size = "du -sh ~/.cache/thumbnails", run = "find ~/.cache/thumbnails -mindepth 1 -delete" },
      { label = `Files untouched for {S.cache_days} days`, size = staleFind("-printf '%s\\n'") .. " | " .. SUM, run = staleFind("-delete") },
    })
  end

  local devOpts = {}
  local function dev(tool, label, run, bad)
    if has(tool) then
      table.insert(devOpts, { label = label, run = run, bad = bad })
    end
  end
  dev("go", "go build cache", "go clean -cache")
  dev("go", "go module cache", "go clean -modcache", true)
  dev("npm", "npm verify", "npm cache verify")
  dev("npm", "npm clean", "npm cache clean --force")
  dev("cargo-cache", "cargo", "cargo cache --autoclean")
  dev("pip", "pip", "pip cache purge")
  dev("yarn", "yarn", "yarn cache clean")
  dev("pnpm", "pnpm", "pnpm store prune")
  if #devOpts > 0 then
    add("dev", "Developer caches", "", "Developer caches", devOpts)
  end

  local contOpts = {}
  if has("docker") and (not dyn or num(data.docker) > 0) then
    table.insert(contOpts, { label = "docker", dry = "docker system df", run = "docker system prune" })
  end
  if has("flatpak") and (not dyn or num(data.flatpak) > 0) then
    table.insert(contOpts, { label = "flatpak", dry = "flatpak uninstall --unused --assumeno", run = "flatpak uninstall --unused" })
  end
  if has("snap") and (not dyn or num(data.snap) > 0) then
    table.insert(contOpts, {
      label = "snap: remove old revisions",
      dry = "snap list --all | grep disabled",
      run = "snap list --all | awk '/disabled/{print $1, $3}' | while read -r n r; do sudo snap remove \"$n\" --revision=\"$r\"; done",
    })
  end
  if #contOpts > 0 then
    add("containers", "Containers", "", "Containers", contOpts)
  end

  if has("pacdiff") then
    local n = num(data.pacdiff)
    if not dyn or n > 0 then
      local opts = { { label = "List files", run = "find /etc -name '*.pacnew' -o -name '*.pacsave'" } }
      if has("meld") then
        table.insert(opts, { label = "Review and merge", run = "sudo DIFFPROG=meld pacdiff" })
      end
      add("leftover", "Leftover configs", `{n}`, "Leftover configs", opts)
    end
  end

  local trash = size("~/.local/share/Trash")
  if not dyn or trash > 4096 then
    add("trash", "Trash", human(trash), "Empty the trash", {
      { label = "Open the trash", open = { "noctabox", "files", "trash://" } },
      { label = "Empty the trash", bad = true, size = "du -sh ~/.local/share/Trash", run = "rm -rf ~/.local/share/Trash/files ~/.local/share/Trash/info ~/.local/share/Trash/expunged" },
    })
  end

  local dlBytes, dlPath = string.match(data.downloads or "", "^(%d+)%s+(.+)$")
  if dlBytes then
    local b = tonumber(dlBytes)
    table.insert(list, row("Downloads", human(b), function() openDir(dlPath) end, b >= 1073741824))
  end

  if #list > 0 then
    table.insert(rows, heading("Directory size monitor"))
    for _, r in ipairs(list) do
      table.insert(rows, r)
    end
  end
end

-- Settings

local function choice(label, key, values)
  local buttons = {}
  local row = nextRow()
  for i, v in ipairs(values) do
    local function pick()
      setSetting(key, v)
      render()
    end
    local id = "c-" .. key .. v
    stop(id, row, i, pick)
    table.insert(buttons, ring(id, ui.button({ text = v, variant = S[key] == v and "primary" or "ghost", controlSize = "sm", flexGrow = 1, onClick = pick }), { flexGrow = 1 }))
  end
  -- Rows of three keep the numbers readable in the narrow pinned panel.
  local rows = { ui.label({ text = label, fontSize = 11, color = "on_surface_variant" }) }
  local per = #buttons > 5 and 3 or #buttons
  for i = 1, #buttons, per do
    table.insert(rows, ui.row({ gap = 4 }, { table.unpack(buttons, i, math.min(i + per - 1, #buttons)) }))
  end
  return ui.column({ gap = 2 }, rows)
end

local function toggle(label, key)
  local on = S[key] == "y"
  local function flip()
    setSetting(key, on and "n" or "y")
    render()
  end
  local id = "g-" .. key
  stop(id, nextRow(), 1, flip)
  return ring(id, ui.button({ text = label, glyph = on and "square-check" or "square", variant = "ghost", controlSize = "sm", contentAlign = "start", onClick = flip }))
end

local function settingsCards()
  local cards = {}
  local function card(items)
    table.insert(cards, ui.column({ fill = "surface_variant", radius = 10, padding = 10, gap = 4, border = "primary", borderWidth = 1 }, items))
  end
  if has("expac") then
    local count = tonumber(S.big_pkgs) or 10
    local function step(delta)
      return function()
        setSetting("big_pkgs", tostring(math.max(0, math.min(100, count + delta))))
        render()
      end
    end
    local stepRow = nextRow()
    local function stepButton(text, delta, stepFn, col)
      local id = "n-" .. text
      stop(id, stepRow, col, stepFn(delta))
      return ring(id, ui.button({ text = text, variant = "ghost", controlSize = "sm", flexGrow = 1, onClick = stepFn(delta) }), { flexGrow = 1 })
    end
    card({
      heading("Biggest packages"),
      ui.label({ text = `List {count} packages (0 hides the list, max 100)`, fontSize = 11, color = "on_surface_variant" }),
      ui.row({ gap = 4, align = "center" }, {
        stepButton("-10", -10, step, 1),
        stepButton("-1", -1, step, 2),
        stepButton("+1", 1, step, 3),
        stepButton("+10", 10, step, 4),
      }),
    })
  end
  card({ heading("Disc alert level"), choice("Warn at percent used", "disk_limit", { "0", "75", "80", "85", "90", "95" }) })
  local function colorButton(c)
    local function pick()
      setSetting("warn", c.hex)
      render()
    end
    local id = "w-" .. c.name
    stop(id, c.row, c.col, pick)
    return ring(id, ui.button({ text = c.name, variant = S.warn == c.hex and "primary" or "ghost", controlSize = "sm", flexGrow = 1, onClick = pick }), { flexGrow = 1 })
  end
  local warnRow1, warnRow2 = nextRow(), nextRow()
  for i, c in ipairs(WARN_COLORS) do
    c.row, c.col = i <= 3 and warnRow1 or warnRow2, i <= 3 and i or i - 3
  end
  local function pickSpectrum()
    noctalia.openColorPicker(S.warn, function(color)
      if color ~= nil then
        setSetting("warn", string.lower(color))
        render()
      end
    end)
  end
  stop("w-pick", nextRow(), 1, pickSpectrum)
  local warnItems = {
    heading("Warning color"),
    ui.label({ text = "Current " .. S.warn, color = S.warn }),
    ui.row({ gap = 4 }, { colorButton(WARN_COLORS[1]), colorButton(WARN_COLORS[2]), colorButton(WARN_COLORS[3]) }),
    ui.row({ gap = 4 }, { colorButton(WARN_COLORS[4]), colorButton(WARN_COLORS[5]) }),
    ring("w-pick", ui.button({ text = "Pick from spectrum", glyph = "palette", variant = "ghost", controlSize = "sm", onClick = pickSpectrum })),
  }
  card(warnItems)
  card({
    heading("Directory size monitor"),
    toggle("Directory size monitor", "dir_size_monitor"),
    toggle("Dynamic menu", "dynamic_menu"),
    ui.label({ text = "Hide rows with nothing to clean", fontSize = 11, color = "on_surface_variant" }),
    choice("Days before a ~/.cache file is stale", "cache_days", { "7", "14", "30", "60", "90" }),
    choice("Days before a thumbnail is old", "thumb_days", { "7", "14", "30", "60" }),
    ui.label({ text = "Names in ~/.cache that are never touched", fontSize = 11, color = "on_surface_variant" }),
    ui.input({ key = "ignore", value = S.cache_ignore, onChange = function(text)
      setSetting("cache_ignore", (string.gsub(text, "[\n']", " ")))
    end }),
  })
  return cards
end

render = function()
  kbd.begin()
  kr = 1
  local settingsView = view == "settings"
  local function switchView()
    kbd.clear()
    view = settingsView and "main" or "settings"
    if view == "main" and dirty then
      dirty = false
      refresh(false)
    end
    render()
  end
  local function doRefresh()
    refresh(false)
    render()
  end
  local function pinOrClose()
    pinSide.close("status", pinned)
    if not pinned then
      pinSide.toggle("status")
    end
  end
  stop("t-view", 1, 1, switchView)
  stop("t-refresh", 1, 2, doRefresh)
  if pinned then
    stop("t-swap", 1, 3, function() pinSide.swap("status", pinned) end)
  end
  stop("t-pin", 1, 4, pinOrClose)
  local pinBtn = ring("t-pin", ui.button({ glyph = pinned and "x" or "pin", variant = "outline", controlSize = "sm", tooltip = pinned and "Close" or "Pin window", onClick = pinOrClose }))
  local viewBtn = ring("t-view", ui.button({ glyph = settingsView and "arrow-left" or "settings", variant = "outline", controlSize = "sm", tooltip = settingsView and "Back" or "Settings", onClick = switchView }))
  local refreshBtn = ring("t-refresh", ui.button({ glyph = "refresh", variant = "outline", controlSize = "sm", tooltip = "Refresh", onClick = doRefresh }))
  local titleItems = {
    logo(),
    ui.label({ text = settingsView and "Status settings" or (running and "Status  (updating)" or "Status") }),
    ui.label({ text = (running or settingsView) and "" or hotkey(pinned and "noctabox pinned status" or "noctabox/status:main"), color = "outline_variant" }),
    ui.spacer({ flexGrow = 1 }),
  }
  if not pinned then
    table.insert(titleItems, viewBtn)
    table.insert(titleItems, refreshBtn)
  end
  table.insert(titleItems, pinBtn)
  if not pinned then
    table.insert(titleItems, ui.button({ glyph = "x", variant = "outline", controlSize = "sm", tooltip = "Close", onClick = function() panel.close() end }))
  end
  local title = ui.row({ gap = 8, align = "center", fill = "surface_variant", radius = 10, padding = 8, border = "primary", borderWidth = 1 }, titleItems)
  local top = ui.row({ gap = 6, align = "center" }, {
    ui.spacer({ flexGrow = 1 }),
    viewBtn,
    refreshBtn,
    pinned and pinSide.dockButton("status", pinned, render) or ui.spacer({ width = 0 }),
    pinned and pinSide.panelButton("status", "main") or ui.spacer({ width = 0 }),
    pinned and ring("t-swap", ui.button({ glyph = "arrows-left-right", variant = "outline", controlSize = "sm", tooltip = "Move to the other side", onClick = function() pinSide.swap("status", pinned) end })) or ui.spacer({ width = 0 }),
  })
  local rows = {}
  if view == "settings" then
    rows = settingsCards()
  else
    for _, build in ipairs({ systemRows, bigRows, discRows, cleanRows }) do
      local items = {}
      build(items)
      if #items > 0 then
        table.insert(rows, ui.column({ fill = "surface_variant", radius = 10, padding = 10, gap = 2, border = "primary", borderWidth = 1 }, items))
      end
    end
    if #rows == 0 then
      table.insert(rows, ui.label({ text = "Reading system state", color = "on_surface_variant" }))
    end
  end
  -- The top bar sits outside the scroll.
  local cursor = kbd.reveal()
  local inList = cursor and not TOP_IDS[cursor]
  local body = ui.scroll({ gap = 8, flexGrow = 1, key = "list", revealKey = inList and "k-" .. cursor or nil }, rows)
  if pinned then
    pinSide.render(pinned, ui.column({ gap = 8, padding = 10, flexGrow = 1 }, { title, top, body }))
  else
    panel.render(ui.column({ fill = solid.fill(), radius = solid.radius(), gap = 8, padding = 12, height = 592 }, { title, body }))
  end
end

-- alt+s drops the cursor so the ignore field can be clicked and typed in.
local function handleKey(chord)
  if chord == "alt+s" then
    kbd.clear()
    render()
  elseif kbd.key(chord) == "moved" then
    render()
  end
end

local function open()
  kbd.clear()
  loadSettings()
  ticks = 0
  view = "main"
  expanded = nil
  render()
  refresh(false)
end

local function tick()
  ticks += 1
  -- a change from the status menu must reach the cleanup rows before the next click
  local path = settingsPath()
  if path and noctalia.readFile(path) ~= loaded then
    loadSettings()
    render()
  end
  if view == "main" and ticks - lastRun >= REFRESH then
    refresh(not fullNext)
    fullNext = false
  end
end

return open, tick, handleKey
end
