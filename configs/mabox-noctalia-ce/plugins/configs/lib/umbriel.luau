--!nonstrict
-- Umbriel CE card: own keys file and a rebuild of umbriel.toml. Only shown when umbriel is installed.
local M = {}

local DIR = (noctalia.getenv("HOME") or "") .. "/.config/mabox-noctalia-ce"

M.installed = false
M.active = string.find(string.lower(noctalia.getenv("XDG_CURRENT_DESKTOP") or ""), "umbriel", 1, true) ~= nil

function M.probe(render)
  noctalia.runAsync({ "sh", "-c", "command -v start-umbriel" }, function(result)
    M.installed = (result.stdout or "") ~= ""
    render()
  end)
end

local function ownKeys()
  noctalia.runAsync({ "setsid", "-f", "sh", "-c",
    'mkdir -p "${1%/*}"; touch "$1"; if command -v geany >/dev/null; then exec geany "$1"; fi; exec xdg-open "$1"', "sh", DIR .. "/umbriel-user.toml" })
end

local function rebuild()
  noctalia.runAsync({ "mb-umbriel-config", DIR .. "/umbriel.toml" }, function(r)
    noctalia.notify("Umbriel", r.code == 0 and "umbriel.toml rebuilt" or ("Rebuild failed: " .. ((r.stderr or ""):match("([^\n]*)\n*$") or "")))
  end)
end

function M.rows()
  return {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = "Own keys", flexGrow = 1, tooltip = "umbriel-user.toml: your keys on top of the CE keys" }),
      ui.button({ key = "umb-keys", glyph = "pencil", variant = "ghost", controlSize = "sm", tooltip = "Edit umbriel-user.toml", onClick = ownKeys }),
    }),
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = "Rebuild config", flexGrow = 1, tooltip = "Write umbriel.toml again from Umbriel's config and the CE keys; applies at the next login" }),
      ui.button({ key = "umb-rebuild", glyph = "refresh", variant = "ghost", controlSize = "sm", tooltip = "Rebuild umbriel.toml", onClick = rebuild }),
    }),
  }
end

return M
