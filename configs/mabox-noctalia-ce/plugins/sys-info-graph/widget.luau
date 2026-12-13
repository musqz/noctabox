--!nonstrict
-- Sys-info-graph desktop widget: dense system overview. A part that is switched off is neither drawn nor collected.

local TICK_MS = 2000
local HISTORY = 60
local PAD = 10
local GUTTER = 16
local MAX_COMMANDS = 8
-- Noctalia runs 8 commands per widget at once; the built-in parts need most of them.
local MAX_RUNNING = 2

local textSize = require("./lib/fs.luau")

-- Settings are read once per render: looking them up for every label overruns the callback's CPU budget.
local scale, font, cardWidth = 1, "", 360

local function fs(base)
  return math.max(6, math.floor(base * scale + 0.5))
end

local function width()
  return cardWidth
end

local sys, pkg, mem = {}, {}, {}
local updates = { list = {}, unchecked = false }
local ram = nil
local ticks = 0
local cpu = { model = "", caches = "", temp = nil, usage = 0, cores = {}, hist = {}, last = {} }
local gpus, gpuNames = {}, {}
local procs = { cpu = {}, ram = {} }
local drives = {}
local io = {}
local net = { info = {}, down = {}, up = {} }
local gpuBusySince, procBusySince = nil, nil
-- Output of the custom commands, keyed by command.
local custom = {}
-- The downloaded cover, and the track whose length is being watched.
local art, seen, liveUrl = {}, {}, nil
local render
-- Cover files carry an instance number: two placed widgets share the data dir.
local INSTANCE = math.random(1, 999999999)
for _, name in ipairs(noctalia.listDir(noctalia.pluginDataDir()) or {}) do
  if string.match(name, "^cover%-") then
    noctalia.removeFile(noctalia.pluginDataDir() .. "/" .. name)
  end
end

local SYSTEM_CMD = [[
[ -r /etc/lsb-release ] && . /etc/lsb-release
printf 'distro\t%s\n' "$DISTRIB_DESCRIPTION"
printf 'ce\t%s\n' "$(pacman -Q mabox-noctalia-ce 2>/dev/null | awk '{sub(/-[^-]+$/, "", $2); print $2}')"
# the running binary, which need not be the packaged one
exe=$(readlink "/proc/$(pgrep -xo -u "$(id -u)" noctalia)/exe")
exe=${exe% (deleted)}
case $exe in ''|/usr/bin/noctalia) exe=noctalia ;; *) printf 'devbuild\t1\n' ;; esac
printf 'noctalia\t%s\n' "$("$exe" --version | awk '{sub(/^v/, "", $2); print $2}')"
printf 'kernel\t%s\n' "$(uname -r)"
printf 'arch\t%s\n' "$(uname -m)"
printf 'host\t%s\n' "$(uname -n)"
printf 'user\t%s\n' "$(id -un)"
printf 'desktop\t%s\n' "${XDG_CURRENT_DESKTOP%%:*}"
printf 'editor\t%s\n' "${EDITOR##*/}"
printf 'session\t%s\n' "$XDG_SESSION_TYPE"
printf 'boot\t%s\n' "$(date -d "$(uptime -s)" '+%x %H:%M')"
]]

-- Update counts come from the lists noctabox updates keeps.
local PKG_CMD = [[
printf 'pkgs\t%s\n' "$(pacman -Qq | wc -l)"
last=$(grep -F 'starting full system upgrade' /var/log/pacman.log | tail -n1 | cut -c2-11)
[ -n "$last" ] && printf 'upgraded\t%s\n' "$(date -d "$last" +%x)"
if [ -d "/usr/lib/modules/$(uname -r)" ]; then printf 'reboot\tnot required\n'; else printf 'reboot\trequired\n'; fi
d="${XDG_RUNTIME_DIR:-/tmp}/noctabox-updates"
[ -d "$d" ] || printf 'unchecked\t1\n'
for s in repo aur flatpak snap npm pipx; do printf 'upd\t%s %s\n' "$s" "$(cat "$d/$s" 2>/dev/null | grep -c .)"; done
]]

local MEM_CMD = [[udevadm info -p /sys/devices/virtual/dmi/id 2>/dev/null | grep '^E: MEMORY_DEVICE_']]

local CPU_CMD = [[
printf 'model\t%s\n' "$(sed -n 's/^model name[^:]*: //p' /proc/cpuinfo | head -n1)"
printf 'caches\t%s\n' "$(LC_ALL=C lscpu -C=NAME,ONE-SIZE 2>/dev/null | awk 'NR>1 {printf "%s%s %s", sep, $1, $2; sep=" · "}')"
for h in /sys/class/hwmon/hwmon*; do
  case $(cat "$h/name") in coretemp|k10temp|zenpower|cpu_thermal) printf 'temp\t%s\n' "$h"; break ;; esac
done
]]

-- One block per card; a value the driver does not report is left out.
local GPU_CMD = [[
emit() { [ -n "$2" ] && printf '%s\t%s\n' "$1" "$2"; }
for c in /sys/class/drm/card[0-9]*; do
  case ${c##*/} in *-*) continue ;; esac
  dev=$c/device
  pci=$(basename "$(readlink -f "$dev")")
  echo card
  emit pci "$pci"
  # lspci and nvidia-smi would wake a suspended card
  [ "$(cat "$dev/power/runtime_status" 2>/dev/null)" = suspended ] && { printf 'asleep\t1\n'; continue; }
  emit name "$(lspci -s "$pci" 2>/dev/null | sed 's/^[^ ]* [^:]*: //; s/ (rev [^)]*)$//')"
  case $(cat "$dev/vendor" 2>/dev/null) in
    0x10de)
      command -v nvidia-smi >/dev/null && nvidia-smi -i "$pci" --query-gpu=clocks.sm,utilization.gpu,memory.used,memory.total,temperature.gpu,fan.speed,power.draw --format=csv,noheader,nounits 2>/dev/null |
        awk -F', ' '{split("clock busy vramUsed vramTotal temp fan power", k, " "); for (i=1; i<=NF; i++) if ($i ~ /^[0-9.]+$/) print k[i] "\t" $i}' ;;
    *)
      emit clock "$(cat "$c/gt_cur_freq_mhz" "$dev/tile0/gt0/freq0/cur_freq" 2>/dev/null | head -n1)"
      emit busy "$(cat "$dev/gpu_busy_percent" 2>/dev/null)"
      v=$(cat "$dev/mem_info_vram_used" 2>/dev/null) && emit vramUsed "$((v / 1048576))"
      v=$(cat "$dev/mem_info_vram_total" 2>/dev/null) && emit vramTotal "$((v / 1048576))"
      for h in "$dev"/hwmon/hwmon*; do
        v=$(cat "$h/freq1_input" 2>/dev/null) && emit clock "$((v / 1000000))"
        v=$(cat "$h/temp1_input" 2>/dev/null) && emit temp "$((v / 1000))"
        v=$(cat "$h/pwm1" 2>/dev/null) && emit fan "$((v * 100 / 255))"
        v=$(cat "$h/power1_average" "$h/power1_input" 2>/dev/null | head -n1); [ -n "$v" ] && emit power "$((v / 1000000))"
      done ;;
  esac
done
]]

-- top's second frame has per-interval CPU; the first is since process start.
local PROC_CMD = [[
read -r l1 l5 l15 run _ < /proc/loadavg
printf 'load\t%s %s %s\n' "$l1" "$l5" "$l15"
printf 'running\t%s\n' "${run%/*}"
printf 'threads\t%s\n' "${run#*/}"
set -- /proc/[0-9]*
printf 'count\t%s\n' "$#"
# an empty HOME keeps a saved toprc from changing the columns
plain_top() { HOME=/nonexistent XDG_CONFIG_HOME=/nonexistent LC_ALL=C top -b -w 100 "$@"; }
plain_top -n2 -d0.5 -o %CPU | awk '/^top -/{n++} n==2 && $1 ~ /^[0-9]+$/ && $12!="top" && $12!="awk" {name=$12; for (i=13; i<=NF; i++) name=name" "$i; print "cpu\t"$1" "$9" "name; if (++c==4) exit}'
plain_top -n1 -o RES | awk 'NR>7 && $1 ~ /^[0-9]+$/ {name=$12; for (i=13; i<=NF; i++) name=name" "$i; print "ram\t"$1" "$6" "name; if (++c==4) exit}'
]]

-- lsblk prints a drive before what is on it; then one temperature file per drive that has a sensor.
local DISK_CMD = [[
lsblk -P -b -e 7 -o NAME,TYPE,MODEL,FSTYPE,LABEL,MOUNTPOINTS,FSUSED,FSSIZE
for d in /sys/block/*; do
  for t in "$d"/device/hwmon*/temp1_input "$d"/device/hwmon/hwmon*/temp1_input; do
    [ -r "$t" ] && { printf 'temp %s %s\n' "${d##*/}" "$t"; break; }
  done
done
]]

-- Addresses are only collected for the private view.
local NET_CMD = [==[
route=$(ip -4 route show default | head -n1)
[ -n "$route" ] || route=$(ip -6 route show default | head -n1)
dev=$(printf '%s' "$route" | sed -n 's/.* dev \([^ ]*\).*/\1/p')
[ -n "$dev" ] || exit 0
printf 'dev\t%s\n' "$dev"
if [ -d "/sys/class/net/$dev/wireless" ]; then printf 'kind\tWi-Fi\n'; else printf 'kind\twired\n'; fi
vpn=$(ip -o link show up | awk -F': ' '$2 ~ /^(wg|tun|tap|ppp|tailscale|proton|nordlynx)/ {sub(/@.*/, "", $2); print $2; exit}')
printf 'vpn\t%s\n' "$vpn"
[ "$1" = private ] || exit 0
printf 'addr\t%s\n' "$(ip -o -4 addr show dev "$dev" | awk '{print $4; exit}')"
printf 'addrsix\t%s\n' "$(ip -o -6 addr show dev "$dev" scope global | awk '{print $4; exit}')"
printf 'gateway\t%s\n' "$(printf '%s' "$route" | sed -n 's/^default via \([^ ]*\).*/\1/p')"
printf 'dns\t%s\n' "$(awk '/^nameserver/ {printf "%s%s", s, $2; s=", "}' /etc/resolv.conf)"
printf 'mac\t%s\n' "$(cat "/sys/class/net/$dev/address")"
[ -n "$vpn" ] && printf 'vpnaddr\t%s\n' "$(ip -o -4 addr show dev "$vpn" | awk '{print $4; exit}')"
command -v iw >/dev/null && printf 'ssid\t%s\n' "$(iw dev "$dev" link 2>/dev/null | sed -n 's/^[[:space:]]*SSID: //p')"
]==]

-- At most 5 plain lines. timeout signals its whole process group, so a command that hangs, floods
-- or leaves a child holding the pipe ends here too.
local CUSTOM_CMD = [[
out=$(timeout -s KILL 5 sh -c 'sh -c "$1" 2>&1 | head -c 4000' sh "$1" </dev/null)
case $? in 124|137) echo 'timed out' ;; esac
printf '%s\n' "$out" | sed 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\t/  /g' | head -n 5 | LC_ALL=C.UTF-8 sed -E 's/^(.{200}).*/\1/'
]]

-- "hide" is one list so the widget window stays short; Configs, Widgets has the switches.
local function on(key)
  local hide = noctalia.getConfig("hide")
  return type(hide) ~= "string" or not string.find(" " .. hide:gsub(",", " ") .. " ", " " .. key .. " ", 1, true)
end

local function fields(text)
  local out = {}
  for key, value in string.gmatch(text or "", "([%a]+)\t([^\n]*)") do
    out[key] = value
  end
  return out
end

local function loadSystem()
  noctalia.runAsync(SYSTEM_CMD, function(r)
    sys = fields(r.stdout)
  end)
end

local function loadPackages()
  noctalia.runAsync(PKG_CMD, function(r)
    pkg = fields(r.stdout)
    local u = { list = {}, unchecked = pkg.unchecked ~= nil }
    for name, n in string.gmatch(r.stdout or "", "upd\t(%S+) (%d+)") do
      table.insert(u.list, { name = name, n = tonumber(n) or 0 })
    end
    updates = u
  end)
end

local function loadModules()
  noctalia.runAsync(MEM_CMD, function(r)
    local slots = {}
    for i, key, value in string.gmatch(r.stdout or "", "MEMORY_DEVICE_(%d+)_([%u_]+)=([^\n]*)") do
      local n = tonumber(i) + 1
      slots[n] = slots[n] or {}
      slots[n][key] = value
    end
    local out = {}
    for n = 1, 64 do
      local s = slots[n]
      local bytes = s and tonumber(s.SIZE)
      if bytes and bytes > 0 then
        local locator = s.LOCATOR or tostring(n)
        table.insert(out, {
          name = string.match(locator, "DIMM[_ ]?(%w+)$") or locator,
          gb = math.floor(bytes / 2 ^ 30 + 0.5),
          speed = tonumber(s.CONFIGURED_SPEED_MTS or s.SPEED_MTS),
          type = s.TYPE,
        })
      end
    end
    mem = out
  end)
end

local function loadProcessor()
  noctalia.runAsync(CPU_CMD, function(r)
    local f = fields(r.stdout)
    cpu.model, cpu.caches, cpu.temp = f.model or "", f.caches or "", f.temp
  end)
end

local function loadFrequency()
  noctalia.runAsync("awk -F: '/^cpu MHz/ {s+=$2; n++} END {if (n) printf \"%.2f GHz\", s/n/1000}' /proc/cpuinfo", function(r)
    cpu.freq = r.stdout
  end)
end

local function sampleCpu()
  local cores = {}
  for name, rest in string.gmatch(noctalia.readFile("/proc/stat") or "", "(cpu%d*) +([%d ]+)") do
    local v = {}
    for n in string.gmatch(rest, "%d+") do
      table.insert(v, tonumber(n))
    end
    local total = 0
    for i = 1, math.min(8, #v) do
      total += v[i]
    end
    local idle = (v[4] or 0) + (v[5] or 0)
    local prev = cpu.last[name]
    local pct = 0
    if prev and total > prev.total then
      pct = math.max(0, math.min(100, 100 * (1 - (idle - prev.idle) / (total - prev.total))))
    end
    cpu.last[name] = { total = total, idle = idle }
    if name == "cpu" then
      cpu.usage = pct
    else
      table.insert(cores, pct)
    end
  end
  cpu.cores = cores
  table.insert(cpu.hist, cpu.usage / 100)
  if #cpu.hist > HISTORY then
    table.remove(cpu.hist, 1)
  end
end

local function loadGpu()
  if gpuBusySince and os.time() - gpuBusySince < 15 then
    return
  end
  gpuBusySince = os.time()
  noctalia.runAsync(GPU_CMD, function(r)
    gpuBusySince = nil
    local out = {}
    for line in string.gmatch(r.stdout or "", "[^\n]+") do
      local key, value = string.match(line, "^(%a+)\t(.*)")
      if line == "card" then
        table.insert(out, {})
      elseif key and #out > 0 then
        out[#out][key] = (key == "name" or key == "pci") and value or tonumber(value)
      end
    end
    for _, g in ipairs(out) do
      gpuNames[g.pci or ""] = g.name or gpuNames[g.pci or ""]
      g.name = gpuNames[g.pci or ""]
    end
    gpus = out
  end)
end

local function loadProcs()
  if procBusySince and os.time() - procBusySince < 15 then
    return
  end
  procBusySince = os.time()
  noctalia.runAsync(PROC_CMD, function(r)
    procBusySince = nil
    local f = fields(r.stdout)
    f.cpu, f.ram = {}, {}
    for key, value, name in string.gmatch(r.stdout or "", "(%a+)\t%d+ (%S+) ([^\n]+)") do
      if key == "cpu" or key == "ram" then
        table.insert(f[key], { value = value, name = name })
      end
    end
    procs = f
  end)
end

local function loadDisks()
  noctalia.runAsync(DISK_CMD, function(r)
    local out, drive = {}, nil
    local seen = {}
    for line in string.gmatch(r.stdout or "", "[^\n]+") do
      local tname, tpath = string.match(line, "^temp (%S+) (%S+)$")
      if tname then
        for _, d in ipairs(out) do
          if d.name == tname then
            d.temp = tpath
          end
        end
      else
        local v = {}
        for key, value in string.gmatch(line, '(%u+)="([^"]*)"') do
          v[key] = value
        end
        if v.TYPE == "disk" then
          drive = { name = v.NAME, model = v.MODEL or "", parts = {} }
          table.insert(out, drive)
        elseif v.TYPE == "rom" then
          drive = nil
        end
        -- btrfs subvolumes give several mount points, separated by a literal \x0a
        local mount = ""
        for m in string.gmatch((v.MOUNTPOINTS or ""):gsub("\\x0a", "\n"), "[^\n]+") do
          if m == "/" or mount == "" then
            mount = m
          end
        end
        local size = tonumber(v.FSSIZE)
        if drive and string.sub(mount, 1, 1) == "/" and size and size > 0 and not seen[mount] then
          seen[mount] = true
          local title = mount == "/" and "Root" or mount == "/boot/efi" and "efi"
            or (v.LABEL ~= "" and v.LABEL) or string.match(mount, "[^/]+$")
          drive.system = drive.system or mount == "/"
          local esp = v.FSTYPE == "vfat" and (mount == "/boot/efi" or mount == "/efi" or mount == "/boot")
          table.insert(drive.parts, { title = title, fstype = v.FSTYPE, used = tonumber(v.FSUSED) or 0, size = size, esp = esp })
        end
      end
    end
    drives = out
  end)
end

-- Disk I/O shows the system disk, or with disks = "all" every disk with something mounted.
local function ioDrives()
  local all = noctalia.getConfig("disks") == "all"
  local out = {}
  for _, d in ipairs(drives) do
    if d.system or (all and #d.parts > 0) then
      table.insert(out, d)
    end
  end
  return out
end

local function sampleIo()
  local now = tonumber(string.match(noctalia.readFile("/proc/uptime") or "", "^([%d%.]+)")) or 0
  local stats = noctalia.readFile("/proc/diskstats") or ""
  for _, d in ipairs(ioDrives()) do
    local rest = string.match(stats, "%s" .. d.name .. " ([^\n]+)")
    if rest then
      local v = {}
      for n in string.gmatch(rest, "%d+") do
        table.insert(v, tonumber(n))
      end
      local x = io[d.name] or { reads = {}, writes = {} }
      io[d.name] = x
      local read, written, busy = v[3] * 512, v[7] * 512, v[10]
      if x.time and now > x.time then
        local dt = now - x.time
        x.readRate, x.writeRate = math.max(0, read - x.read) / dt, math.max(0, written - x.written) / dt
        x.busy = math.max(0, math.min(100, (busy - x.busyMs) / dt / 10))
        table.insert(x.reads, x.readRate)
        table.insert(x.writes, x.writeRate)
        if #x.reads > HISTORY then
          table.remove(x.reads, 1)
          table.remove(x.writes, 1)
        end
      end
      x.time, x.read, x.written, x.busyMs = now, read, written, busy
    end
  end
end

local function loadNetwork()
  local view = noctalia.getConfig("private") == true and "private" or ""
  noctalia.runAsync({ "sh", "-c", NET_CMD, "sh", view }, function(r)
    net.info, net.loaded = fields(r.stdout), true
  end)
end

local function sampleNet()
  local dev = net.info.dev
  if not dev then
    return
  end
  local escaped = dev:gsub("%p", "%%%0")
  local rest = string.match("\n" .. (noctalia.readFile("/proc/net/dev") or ""), "\n%s*" .. escaped .. ":([^\n]+)")
  if not rest then
    return
  end
  local v = {}
  for n in string.gmatch(rest, "%d+") do
    table.insert(v, tonumber(n))
  end
  local now = tonumber(string.match(noctalia.readFile("/proc/uptime") or "", "^([%d%.]+)")) or 0
  if net.dev == dev and now > net.time then
    local dt = now - net.time
    net.downRate, net.upRate = math.max(0, v[1] - net.rx) / dt, math.max(0, v[9] - net.tx) / dt
    table.insert(net.down, net.downRate)
    table.insert(net.up, net.upRate)
    if #net.down > HISTORY then
      table.remove(net.down, 1)
      table.remove(net.up, 1)
    end
  end
  net.dev, net.time, net.rx, net.tx = dev, now, v[1], v[9]
end

-- Configs, Widgets writes this file: one "seconds<TAB>title<TAB>command" line each.
local function commands()
  local base = noctalia.getenv("XDG_CONFIG_HOME")
  if not base or base == "" then
    base = (noctalia.getenv("HOME") or "") .. "/.config"
  end
  local out = {}
  for line in string.gmatch(noctalia.readFile(base .. "/mabox-noctalia-ce/sys-info-graph.commands") or "", "[^\n]+") do
    local every, title, command = string.match(line, "^(%d+)\t([^\t]*)\t(.+)$")
    if command and #out < MAX_COMMANDS then
      table.insert(out, { every = math.max(2, tonumber(every) or 10), title = title, command = command })
    end
  end
  return out
end

local function loadCustom(force)
  local now = os.time()
  local running = 0
  for _, x in pairs(custom) do
    if x.busy and now - x.busy < 15 then
      running += 1
    end
  end
  for _, c in ipairs(commands()) do
    local x = custom[c.command] or {}
    custom[c.command] = x
    local idle = not x.busy or now - x.busy >= 15
    if idle and running < MAX_RUNNING and (force or not x.ran or now - x.ran >= c.every) then
      -- Noctalia refuses a ninth command at once; a refused one is tried again next tick
      if noctalia.runAsync({ "sh", "-c", CUSTOM_CMD, "sh", c.command }, function(r)
        x.busy, x.out = nil, r.stdout or ""
      end) then
        x.busy, x.ran = now, now
        running += 1
      end
    end
  end
end

local function bytes(n)
  if n >= 2 ^ 40 then
    return string.format("%.1f TiB", n / 2 ^ 40)
  elseif n >= 2 ^ 30 then
    return string.format("%.1f GiB", n / 2 ^ 30)
  elseif n >= 2 ^ 20 then
    return string.format("%.1f MiB", n / 2 ^ 20)
  elseif n >= 1024 then
    return string.format("%.0f KiB", n / 1024)
  end
  return string.format("%.0f B", n)
end

local function label(text, color, props)
  props = props or {}
  props.text = text
  props.color = color or "on_surface"
  props.fontSize = props.fontSize or fs(11)
  props.maxLines = 1
  if font ~= "" then
    props.fontFamily = font
  end
  return ui.label(props)
end

-- Folded sections, kept in a file so the choice survives a restart.
local FOLD_FILE = noctalia.pluginDataDir() .. "/folded"
local folded, folds = {}, 0
for key in string.gmatch(noctalia.readFile(FOLD_FILE) or "", "[^\n]+") do
  folded[key] = true
end

local function fold(key)
  local shut = not folded[key] or nil
  -- re-read: a second widget writes the same file
  folded = {}
  for k in string.gmatch(noctalia.readFile(FOLD_FILE) or "", "[^\n]+") do
    folded[k] = true
  end
  folded[key] = shut
  folds += 1
  local keys = {}
  for k in pairs(folded) do
    table.insert(keys, k)
  end
  noctalia.writeFile(FOLD_FILE, table.concat(keys, "\n"))
  render()
end

-- Adds a section's title line; true when the section is folded.
local function header(body, glyph, title)
  table.insert(body, ui.row({ gap = 6, align = "center", onClick = function() fold(title) end }, {
    ui.glyph({ name = glyph, size = fs(15), color = "primary" }),
    label(title, "on_surface", { fontSize = fs(12), fontWeight = "bold" }),
    ui.box({ flexGrow = 1, height = 1, fill = "primary/0.6" }),
    label(folded[title] and "▸" or "▾", "primary", { fontSize = fs(9) }),
  }))
  return folded[title]
end

-- The same for a part within a section, remembered as `key` (the title when not given).
local function subheader(body, title, note, key)
  key = key or title
  table.insert(body, ui.row({ gap = 6, align = "center", onClick = function() fold(key) end }, {
    label((folded[key] and "▸ " or "▾ ") .. title, "primary", { fontSize = fs(9) }),
    ui.box({ flexGrow = 1, height = 1, fill = "outline_variant" }),
    label(note or "", "on_surface_variant", { fontSize = fs(9) }),
  }))
  return folded[key]
end

-- A label ignores `width`, so the key column is a fixed-width row around it.
local function keyCell(text)
  return ui.row({ width = fs(66) }, { label(text, "on_surface_variant") })
end

-- One tree line: a left pair and an optional right pair whose value is right-aligned.
local function line(branch, key, value, key2, value2, color2, color)
  local inner = width() - 2 * PAD
  local left = key2 and math.floor(inner * 0.56) or inner
  local cells = {
    ui.row({ gap = 4, width = left }, {
      label(branch, "outline"),
      keyCell(key),
      label(value or "", color or "on_surface", { flexGrow = 1 }),
    }),
  }
  if key2 then
    table.insert(cells, ui.row({ gap = 4, flexGrow = 1 }, {
      label(key2, "on_surface_variant"),
      label(value2 or "", color2 or "on_surface", { flexGrow = 1, textAlign = "end" }),
    }))
  end
  return ui.row({ gap = 0 }, cells)
end

local function bar(pct)
  return ui.row({ gap = 6, align = "center" }, {
    ui.progress({ progress = pct / 100, fill = "primary", track = "surface_variant", height = fs(8), radius = 2, flexGrow = 1 }),
    label(string.format("%d%%", pct), "on_surface", { width = fs(30), textAlign = "end" }),
  })
end

local function uptime()
  local secs = tonumber(string.match(noctalia.readFile("/proc/uptime") or "", "^(%d+)")) or 0
  local d, h, m, s = secs // 86400, (secs % 86400) // 3600, (secs % 3600) // 60, secs % 60
  if d > 0 then
    return string.format("%dd %dh %dm", d, h, m)
  end
  return string.format("%dh %02dm %02ds", h, m, s)
end

local function updatesText()
  if updates.unchecked then
    return "not checked yet", "on_surface_variant"
  end
  local total, parts = 0, {}
  for _, u in ipairs(updates.list) do
    total += u.n
    if u.n > 0 then
      table.insert(parts, u.n .. " " .. u.name)
    end
  end
  if total == 0 then
    return "0", "on_surface"
  end
  return total .. " (" .. table.concat(parts, ", ") .. ")", "tertiary"
end

local function information(body)
  if not (on("system") or on("packages") or on("time")) then
    return
  end
  if header(body, "info-circle", "SYSTEM INFORMATION") then
    return
  end
  if on("system") and not subheader(body, "SYSTEM") then
    table.insert(body, line("├", "System:", sys.distro, "Mabox CE:", sys.ce))
    local version = sys.devbuild and sys.noctalia and (sys.noctalia .. " · dev build") or sys.noctalia
    table.insert(body, line("├", "Noctalia:", version, "Editor:", sys.editor, nil, sys.devbuild and "error"))
    table.insert(body, line("├", "Kernel:", sys.kernel, "Arch:", sys.arch))
    table.insert(body, line("├", "Host:", sys.host, "User:", sys.user))
    table.insert(body, line("└", "Desktop:", sys.desktop, "Display:", sys.session))
  end
  if on("packages") and not subheader(body, "PACKAGES") then
    local utext, ucolor = updatesText()
    table.insert(body, line("├", "Packages:", pkg.pkgs and (pkg.pkgs .. " (pacman)")))
    table.insert(body, ui.row({ gap = 4 }, {
      label("├", "outline"),
      keyCell("Updates:"),
      label(utext, ucolor, { flexGrow = 1 }),
    }))
    table.insert(body, line("└", "Reboot:", pkg.reboot, "Upgraded:", pkg.upgraded))
  end
  if on("time") and not subheader(body, "TIME") then
    table.insert(body, line("└", "Uptime:", uptime(), "Start:", sys.boot))
  end
end

-- Threads in a grid of four.
local function threadBars(body)
  local cell = math.floor((width() - 2 * PAD - 3 * 8) / 4)
  local row = {}
  for i, pct in ipairs(cpu.cores) do
    table.insert(row, ui.row({ gap = 3, width = cell, align = "center" }, {
      ui.row({ width = fs(22) }, { label("C" .. i, "on_surface_variant", { fontSize = fs(9) }) }),
      ui.progress({ progress = pct / 100, fill = "primary", track = "surface_variant", height = fs(7), radius = 2, flexGrow = 1 }),
      label(string.format("%d%%", pct), "on_surface", { fontSize = fs(9), width = fs(26), textAlign = "end" }),
    }))
    if #row == 4 or i == #cpu.cores then
      table.insert(body, ui.row({ gap = 8 }, row))
      row = {}
    end
  end
end

local function processor(body)
  if not on("processor") then
    return
  end
  if header(body, "cpu", "PROCESSOR") then
    return
  end
  table.insert(body, line("├", "Model:", cpu.model))
  table.insert(body, line("├", "Cache:", cpu.caches))
  local temp = cpu.temp and tonumber(noctalia.readFile(cpu.temp .. "/temp1_input") or "")
  local max = cpu.temp and tonumber(noctalia.readFile(cpu.temp .. "/temp1_max") or "")
  local ttext = temp and string.format("%d °C", temp // 1000)
  if ttext and max then
    ttext ..= string.format(" · max %d °C", max // 1000)
  end
  table.insert(body, line(temp and "├" or "└", "Frequency:", cpu.freq))
  if ttext then
    table.insert(body, line("└", "Temp:", ttext))
  end
  table.insert(body, ui.graph({ values = { table.unpack(cpu.hist) }, color = "primary", lineWidth = 1.5, fillOpacity = 0.2, height = fs(36) }))
  table.insert(body, bar(math.floor(cpu.usage + 0.5)))
  if on("threads") then
    threadBars(body)
  end
end

local function gpu(body)
  if not on("gpu") or #gpus == 0 then
    return
  end
  if header(body, "device-desktop", "GPU") then
    return
  end
  for _, g in ipairs(gpus) do
    -- lspci names read "Vendor Chip [Marketing name]"
    local name = g.name or "unknown"
    local vendor = string.match(name, "^(%a+)") or ""
    local short = string.match(name, "%[([^%[%]]+)%]$")
    table.insert(body, line("├", "Model:", short and (vendor .. " " .. short) or name))
    local details = {}
    if g.clock then
      table.insert(details, string.format("%d MHz", g.clock))
    end
    if g.temp then
      table.insert(details, string.format("%d °C", g.temp))
    end
    if g.fan then
      table.insert(details, string.format("fan %d%%", g.fan))
    end
    if g.power then
      table.insert(details, string.format("%d W", g.power))
    end
    if g.asleep then
      table.insert(body, line("└", "State:", "asleep"))
    else
      table.insert(body, line("└", "Clock:", table.concat(details, " · ")))
    end
    if g.busy then
      table.insert(body, label("Usage", "on_surface_variant"))
      table.insert(body, bar(math.floor(g.busy + 0.5)))
    end
    if g.vramUsed and g.vramTotal and g.vramTotal > 0 then
      table.insert(body, ui.row({ gap = 6 }, {
        label("VRAM", "on_surface_variant", { flexGrow = 1 }),
        label(string.format("%.2f GiB / %.1f GiB", g.vramUsed / 1024, g.vramTotal / 1024)),
      }))
      table.insert(body, bar(math.floor(100 * g.vramUsed / g.vramTotal + 0.5)))
    end
  end
end

-- top prints resident memory in KiB, or with an m/g suffix
local function ramText(value)
  local num, unit = string.match(value, "^([%d%.]+)(%a?)$")
  local kib = (tonumber(num) or 0) * (unit == "g" and 1048576 or unit == "m" and 1024 or 1)
  return bytes(kib * 1024)
end

local function topCell(title, list, format)
  local rows = { label(title, "primary", { fontSize = fs(9), fontWeight = "bold" }) }
  for _, p in ipairs(list) do
    table.insert(rows, ui.row({ gap = 6 }, {
      label(p.name, "on_surface", { flexGrow = 1 }),
      label(format(p.value), "primary"),
    }))
  end
  return ui.column({ gap = 1, width = math.floor((width() - 2 * PAD - 16) / 2) }, rows)
end

local function processes(body)
  if not on("processes") then
    return
  end
  if header(body, "activity", "PROCESSES") then
    return
  end
  table.insert(body, ui.row({ gap = 6 }, {
    label("Processes: " .. (procs.count or ""), "on_surface", { flexGrow = 1 }),
    label("Running: " .. (procs.running or ""), "on_surface", { flexGrow = 1 }),
    label("Threads: " .. (procs.threads or "")),
  }))
  local l1, l5, l15 = string.match(procs.load or "", "(%S+) (%S+) (%S+)")
  table.insert(body, ui.row({ gap = 10 }, {
    label("Load:", "on_surface_variant", { flexGrow = 1 }),
    label("1m " .. (l1 or "")),
    label("5m " .. (l5 or "")),
    label("15m " .. (l15 or "")),
  }))
  table.insert(body, ui.row({ gap = 16 }, {
    topCell("TOP CPU", procs.cpu, function(v) return v .. "%" end),
    topCell("TOP RAM", procs.ram, ramText),
  }))
end

local function memory(body)
  if not on("memory") then
    return
  end
  if header(body, "stack-2", "MEMORY") then
    return
  end
  if ram then
    table.insert(body, ui.row({ gap = 6 }, {
      label("RAM", "on_surface_variant", { flexGrow = 1 }),
      label(string.format("%.2f GiB / %.1f GiB", ram.usedMb / 1024, ram.totalMb / 1024)),
    }))
    table.insert(body, bar(math.floor(ram.usagePercent + 0.5)))
  end
  if #mem == 0 then
    return
  end
  local first = mem[1]
  local kind = (first.type or "RAM") .. (first.speed and ("-" .. first.speed) or "")
  local total = 0
  for _, m in ipairs(mem) do
    total += m.gb
  end
  if subheader(body, kind, #mem .. " modules · " .. total .. " GB", "ram") then
    return
  end
  for i, m in ipairs(mem) do
    table.insert(body, line(i == #mem and "└" or "├", m.name .. ":", m.gb .. " GB", "", m.speed and (m.speed .. " MT/s")))
  end
end

-- Two rate histories in one graph, scaled to their peak (at least 1 MiB/s).
local function rateGraph(first, second, height)
  local peak = 1024 * 1024
  for i = 1, #first do
    peak = math.max(peak, first[i], second[i])
  end
  local a, b = {}, {}
  for i = 1, #first do
    a[i], b[i] = first[i] / peak, second[i] / peak
  end
  return ui.graph({ values = a, values2 = b, color = "primary", color2 = "tertiary", lineWidth = 1.5, fillOpacity = 0.2, height = fs(height or 30) })
end

local function network(body)
  if not on("network") then
    return
  end
  if header(body, "network", "NETWORK") then
    return
  end
  local n = net.info
  if not n.dev then
    table.insert(body, label(net.loaded and "not connected" or "…", "on_surface_variant"))
    return
  end
  -- USB adapters carry their MAC address in the name (enx..., wlx...).
  local private = noctalia.getConfig("private") == true
  local name = (private or not (string.match(n.dev, "^enx") or string.match(n.dev, "^wlx"))) and n.dev or "USB adapter"
  table.insert(body, line("├", "Interface:", name .. " (" .. (n.kind or "") .. ")", "VPN:", n.vpn ~= "" and "on" or "off"))
  table.insert(body, ui.row({ gap = 6 }, {
    label("Up: " .. bytes(net.upRate or 0) .. "/s", "tertiary", { flexGrow = 1 }),
    label("Down: " .. bytes(net.downRate or 0) .. "/s", "primary"),
  }))
  table.insert(body, rateGraph(net.down, net.up))
  table.insert(body, ui.row({ gap = 6 }, {
    label("Sent: " .. bytes(net.tx or 0), "on_surface_variant", { flexGrow = 1 }),
    label("Received: " .. bytes(net.rx or 0), "on_surface_variant"),
  }))
  -- below the traffic, so folding them does not move it
  if private and not subheader(body, "ADDRESSES", nil, "net-addr") then
    local rows = {
      { "SSID:", n.ssid }, { "IPv4:", n.addr }, { "IPv6:", n.addrsix }, { "Gateway:", n.gateway },
      { "DNS:", n.dns }, { "MAC:", n.mac }, { "VPN IP:", n.vpnaddr },
    }
    local shown = {}
    for _, r in ipairs(rows) do
      if r[2] and r[2] ~= "" then
        table.insert(shown, r)
      end
    end
    for i, r in ipairs(shown) do
      table.insert(body, line(i == #shown and "└" or "├", r[1], r[2]))
    end
  end
end

local function diskIo(body)
  if not on("diskio") then
    return
  end
  local list = ioDrives()
  if #list == 0 then
    return
  end
  if header(body, "database", "DISK I/O") then
    return
  end
  -- several disks get a short block each, or the card outgrows the screen
  local short = #list > 1
  for _, d in ipairs(list) do
    local x = io[d.name] or { reads = {}, writes = {} }
    local write = label("Write: " .. bytes(x.writeRate or 0) .. "/s", "tertiary", { flexGrow = 1 })
    local read = label("Read: " .. bytes(x.readRate or 0) .. "/s", "primary")
    local items = {}
    if short then
      table.insert(items, ui.row({ gap = 6 }, { label(d.name, "on_surface", { fontWeight = "bold" }), write, read }))
      table.insert(items, rateGraph(x.reads, x.writes, 18))
    else
      table.insert(items, ui.row({ gap = 6 }, {
        label(d.name, "on_surface", { fontWeight = "bold" }),
        label(d.model, "on_surface_variant", { flexGrow = 1 }),
        label(string.format("Busy: %d%%", x.busy or 0)),
      }))
      table.insert(items, ui.row({ gap = 6 }, { write, read }))
      table.insert(items, rateGraph(x.reads, x.writes))
      local temp = d.temp and tonumber(noctalia.readFile(d.temp) or "")
      table.insert(items, ui.row({ gap = 6 }, {
        label("Written: " .. bytes(x.written or 0), "on_surface_variant", { flexGrow = 1 }),
        label(temp and string.format("%d °C", temp // 1000) or "", "on_surface_variant", { flexGrow = 1 }),
        label("Read: " .. bytes(x.read or 0), "on_surface_variant"),
      }))
    end
    table.insert(body, ui.column({ key = "io-" .. d.name .. (short and "s" or ""), gap = 2 }, items))
  end
end

local function filesystem(body)
  if not on("filesystem") then
    return
  end
  if header(body, "folder", "FILESYSTEM") then
    return
  end
  for _, d in ipairs(drives) do
    if #d.parts > 0 then
      -- keyed per drive: mounting one must not hand its row props to the next
      local items = {}
      local shut = subheader(items, d.name, d.model, "fs:" .. d.name)
      for _, p in ipairs(d.parts) do
        -- the boot partition hardly changes: only worth a line when it runs full
        if p.esp and p.used / p.size < 0.8 then
          continue
        end
        table.insert(items, ui.row({ gap = 6 }, {
          label(p.title .. " (" .. p.fstype .. ")", "on_surface", { flexGrow = 1 }),
          label(bytes(p.used) .. " / " .. bytes(p.size), "on_surface_variant"),
        }))
        table.insert(items, bar(math.floor(100 * p.used / p.size + 0.5)))
      end
      if #items > 1 then
        table.insert(body, ui.column({ key = "fs-" .. d.name, gap = 2 }, shut and { items[1] } or items))
      end
    end
  end
end

local function customCommands(body)
  if not on("custom") then
    return
  end
  local list = commands()
  if #list == 0 then
    return
  end
  if header(body, "terminal-2", "CUSTOM") then
    return
  end
  for i, c in ipairs(list) do
    local x = custom[c.command]
    local items = {}
    if not subheader(items, c.title, nil, "cmd:" .. c.command) then
      for text in string.gmatch(x and x.out or "…", "[^\n]+") do
        table.insert(items, label(text))
      end
    end
    table.insert(body, ui.column({ key = "cmd" .. i, gap = 2 }, items))
  end
end

local function clock(ms)
  local s = math.floor(ms / 1000)
  if s >= 3600 then
    return string.format("%d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
  end
  return string.format("%d:%02d", s // 60, s % 60)
end

-- The file to draw for an art URL. Web art and mpv's embedded art are saved first; only the last one is kept.
local function coverPath(url)
  local encoded = string.match(url, "^file://(.*)")
  if encoded then
    return (string.gsub(encoded, "%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
  end
  if string.sub(url, 1, 1) == "/" then
    return url
  end
  local web = string.match(url, "^https?://")
  local comma = not web and string.match(url, "^data:image/[%w+.-]+;base64,()")
  if not (web or comma) then
    return nil
  end
  -- another widget's load clears the shared cover files
  local gone = art.ready and not noctalia.fileExists(art.path)
  if art.url ~= url or gone or (art.retry and os.time() >= art.retry) then
    -- sampled: a data URL is too long to hash in full within the callback's CPU budget
    local hash = #url
    for i = 1, #url, math.max(1, #url // 256) do
      hash = (hash * 31 + string.byte(url, i)) % 2147483647
    end
    local old, path = art.path, noctalia.pluginDataDir() .. "/cover-" .. INSTANCE .. "-" .. hash
    art = { url = url, path = path }
    local mine = art
    local function done(ok)
      if art ~= mine then
        -- the track moved on while this one was being fetched
        if art.path ~= path then
          noctalia.removeFile(path)
        end
      elseif ok then
        art.ready = true
        render()
      else
        art.retry = os.time() + 30
      end
    end
    local started = false
    if web then
      started = noctalia.download(url, path, done)
    elseif noctalia.writeFile(path .. ".b64", string.sub(url, comma)) then
      -- refused while eight other commands run
      started = noctalia.runAsync({ "sh", "-c", 'base64 -d "$1.b64" >"$1"; rc=$?; rm -f "$1.b64"; exit $rc', "sh", path }, function(r)
        done(r.exitCode == 0)
      end)
      if not started then
        noctalia.removeFile(path .. ".b64")
      end
    end
    if not started then
      art.retry = os.time() + 2
    end
    if old and old ~= path then
      noctalia.removeFile(old)
    end
  end
  return art.ready and art.path or nil
end

local function mediaButton(glyph, action)
  return ui.button({ key = "media-" .. glyph, glyph = glyph, variant = "outline", controlSize = "sm", flexGrow = 1, onClick = function()
    local cmd = { "noctalia", "msg", "media", action }
    -- with a callback it is refused while eight other commands run; the next tick redraws then
    if not noctalia.runAsync(cmd, function() render() end) then
      noctalia.runAsync(cmd)
    end
  end })
end

local function media(body)
  if not on("media") then
    return
  end
  local p = noctalia.mediaPlayer()
  if not p then
    return
  end
  if header(body, "music", "MEDIA") then
    return
  end
  local artists = table.concat(p.artists, ", ")
  local texts = {
    label(p.title ~= "" and p.title or p.identity, "on_surface", { fontWeight = "bold" }),
    label(artists ~= "" and artists or p.identity, "on_surface_variant"),
  }
  if p.album ~= "" then
    table.insert(texts, label(p.album, "on_surface_variant", { fontSize = fs(9) }))
  end
  local cover = p.artUrl ~= "" and coverPath(p.artUrl)
  local info = ui.column({ key = "media-text", gap = 2, flexGrow = 1 }, texts)
  if cover then
    table.insert(body, ui.row({ key = "media-art", gap = 8, align = "center" }, {
      ui.image({ path = cover, width = fs(56), height = fs(56), radius = 4, fit = "cover" }),
      info,
    }))
  else
    table.insert(body, info)
  end
  -- A radio stream reports a length that keeps growing: no progress bar for those.
  -- One correction of the length is normal; the stream URL is remembered across its song titles.
  local track = p.url .. "\n" .. p.trackId .. "\n" .. p.title
  if seen.track ~= track then
    seen = { track = track, length = p.lengthMs, grown = 0 }
  elseif p.lengthMs > seen.length then
    seen.grown += seen.length > 0 and 1 or 0
    seen.length = p.lengthMs
    if seen.grown > 1 and p.url ~= "" then
      liveUrl = p.url
    end
  end
  if p.lengthMs > 0 and seen.grown < 2 and (liveUrl == nil or p.url ~= liveUrl) then
    table.insert(body, ui.row({ key = "media-progress", gap = 6, align = "center" }, {
      label(clock(p.positionMs), "on_surface_variant", { fontSize = fs(9) }),
      ui.progress({ progress = p.positionMs / p.lengthMs, fill = "primary", track = "surface_variant", height = fs(6), radius = 2, flexGrow = 1 }),
      label(clock(p.lengthMs), "on_surface_variant", { fontSize = fs(9) }),
    }))
  end
  table.insert(body, ui.row({ key = "media-buttons", gap = 6 }, {
    mediaButton("player-skip-back", "previous"),
    mediaButton(p.status == "Playing" and "player-pause" or "player-play", "toggle"),
    mediaButton("player-stop", "stop"),
    mediaButton("player-skip-forward", "next"),
  }))
end

-- The names "right" lists, in drawing order.
local PARTS = {
  { "info", information }, { "processor", processor }, { "gpu", gpu }, { "memory", memory }, { "processes", processes },
  { "network", network }, { "diskio", diskIo }, { "filesystem", filesystem }, { "media", media },
  { "custom", customCommands },
}

function render()
  scale = textSize(1000) / 1000
  local name = noctalia.getConfig("font")
  font = type(name) == "string" and name or ""
  cardWidth = math.max(260, math.min(700, tonumber(noctalia.getConfig("width")) or 360))
  local two = noctalia.getConfig("two_columns") == true
  local right = " " .. tostring(noctalia.getConfig("right") or "") .. " "
  local columns = { {}, {} }
  -- A keyed column per section: Noctalia keeps old props on a reused node when rows come and go.
  for i, part in ipairs(PARTS) do
    local items = {}
    part[2](items)
    if #items > 0 then
      local n = two and string.find(right, " " .. part[1] .. " ", 1, true) and 2 or 1
      table.insert(columns[n], ui.column({ key = "part" .. i .. "-" .. folds, gap = 2, paddingV = fs(3) }, items))
    end
  end

  -- both are drawn even when one is empty: the saved widget box is two columns wide
  local body, total = columns[1], width()
  if two then
    local inner = width() - 2 * PAD
    total = 2 * inner + GUTTER + 2 * PAD
    body = { ui.row({ key = "columns", gap = GUTTER, align = "start" }, {
      ui.column({ key = "left", gap = 2, width = inner }, columns[1]),
      ui.column({ key = "right", gap = 2, width = inner }, columns[2]),
    }) }
  end

  local card = ui.column({
    key = "card",
    gap = 2,
    padding = PAD,
    width = total,
    fill = "surface/0.85",
    radius = math.max(0, math.min(32, tonumber(noctalia.getConfig("radius")) or 8)),
    border = "outline",
    borderWidth = 1,
  }, body)
  -- Noctalia fits and centres the widget in its saved box: a constant height keeps text size and top in place
  local height = math.max(0, math.min(2000, tonumber(noctalia.getConfig("height")) or 0))
  -- a larger Text size makes the card taller
  height = math.floor(height * math.max(1, scale))
  desktopWidget.render(height > 0 and ui.column({ width = total, height = height }, { card }) or card)
end

local function load(now)
  -- every ~10 min for what rarely changes, every minute for packages
  if now or ticks % 300 == 0 then
    if on("system") or on("time") then
      loadSystem()
    end
    if on("memory") then
      loadModules()
    end
    if on("processor") then
      loadProcessor()
    end
  end
  if (now or ticks % 30 == 0) and on("packages") then
    loadPackages()
  end
  if (now or ticks % 30 == 0) and (on("filesystem") or on("diskio")) then
    loadDisks()
  end
  -- every 2nd tick: the process sample itself takes 0.5 s
  if now or ticks % 2 == 0 then
    if on("processor") then
      loadFrequency()
    end
    if on("gpu") then
      loadGpu()
    end
    if on("processes") then
      loadProcs()
    end
  end
  if (now or ticks % 5 == 0) and on("network") then
    loadNetwork()
  end
end

function update()
  if on("memory") then
    local s = noctalia.systemStats()
    ram = s and s.ram or ram
  end
  if on("processor") then
    sampleCpu()
  end
  if on("diskio") then
    sampleIo()
  end
  if on("network") then
    sampleNet()
  end
  load(false)
  if on("custom") then
    loadCustom(false)
  end
  ticks += 1
  render()
end

function onConfigChanged()
  load(true)
  if on("custom") then
    loadCustom(true)
  end
  render()
end

noctalia.setUpdateInterval(TICK_MS)
desktopWidget.setWantsSecondTicks(false)
render()
