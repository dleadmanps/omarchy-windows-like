-- Omarchy's floating workspaces focus on click: workspace-modes.lua turns
-- Hyprland's follow_mouse off while one is active. With hover focus on, the
-- window under the pointer becomes active there too, the way it does on a tiled
-- workspace (and on Windows with "activate a window by hovering over it").
--
-- Omarchy sets follow_mouse as the active workspace changes, as a monitor gains
-- focus and as a workspace changes mode, so it is put back after each of those.
-- Leaving a floating workspace is left to Omarchy, which restores the user's own
-- setting then.

local M = {}

local HOVER = 1
local MODES_DIR = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state")) .. "/omarchy/workspace-layouts"

-- Each workspace's mode, and the default for those without one, as Omarchy
-- knows them: read from the files it saved, then followed as they change.
local modes = {}
local default_mode = nil

local function saved_mode(name, field)
  local file = io.open(MODES_DIR .. "/" .. name .. ".lua")
  if not file then
    return nil
  end

  local text = file:read("*a") or ""
  file:close()
  return text:match(field .. '%s*=%s*"([%a]+)"')
end

local function floating(id)
  id = tonumber(id)
  if not id or id < 1 then
    return false
  end

  local key = tostring(id)
  if modes[key] == nil then
    modes[key] = saved_mode(key, "mode") or false
  end

  if modes[key] then
    return modes[key] == "floating"
  end

  return default_mode == "floating"
end

local function apply()
  local workspace = hl.get_active_workspace()
  if workspace and floating(workspace.id) and hl.get_config("input.follow_mouse") ~= HOVER then
    hl.config({ input = { follow_mouse = HOVER } })
  end
end

-- After Omarchy has had its turn with the event.
local function apply_soon()
  hl.timer(apply, { timeout = 1, type = "oneshot" })
end

-- Super + L and the menu change a workspace's mode through o.workspace_mode
-- before saving it, so the change is followed from there. Omarchy defines it
-- after the toggles load, so this waits for the rest of the config.
local function follow_mode_changes()
  if not (o and type(o.workspace_mode) == "function") or o.workspace_mode == M.workspace_mode then
    return
  end

  local workspace_mode = o.workspace_mode
  M.workspace_mode = function(spec)
    local result = workspace_mode(spec)
    if type(spec) == "table" then
      if spec.default then
        default_mode = spec.default
      elseif spec.workspace then
        modes[tostring(spec.workspace)] = spec.mode or false
      end
    end
    apply()
    return result
  end
  o.workspace_mode = M.workspace_mode
end

function M.setup()
  default_mode = saved_mode("default", "default")

  hl.on("workspace.active", apply_soon)
  hl.on("monitor.focused", apply_soon)
  hl.timer(function()
    follow_mode_changes()
    apply()
  end, { timeout = 1, type = "oneshot" })
end

return M
