-- Back, forward and refresh on the titlebar, drawn by Omarchy's titlebar plugin
-- (hyprbars) so they move with the window. That plugin's buttons are the same
-- on every window, so the web-nav script they run only acts on web apps and
-- browsers. The address field beside the title is the shell's (WebNav.qml).
--
-- Omarchy adds the window buttons as the config loads (4.5: once something
-- floats); these are added after it, which puts them to the left of minimize.
-- The titlebars draw Omarchy's buttons as shapes and these as text, so the
-- glyphs are the ones that sit centred at the shapes' weight. They are
-- added again whenever the titlebar plugin has been loaded since, as its
-- buttons go with each config load.

local M = {}

local function theme_colors()
  local colors = {}
  local file = io.open(os.getenv("HOME") .. "/.local/state/omarchy/current/theme/colors.toml", "r")
  if file then
    for line in file:lines() do
      local key, value = line:match('^%s*([%w_]+)%s*=%s*"#(%x%x%x%x%x%x)"')
      if key then
        colors[key] = "rgb(" .. value .. ")"
      end
    end
    file:close()
  end

  return { foreground = colors.foreground or "rgb(c0caf5)" }
end

local added = false

local function add_buttons(script)
  if added or not (hl.plugin and hl.plugin.hyprbars and hl.plugin.hyprbars.add_button) then
    return
  end
  added = true

  local colors = theme_colors()
  -- Added right to left, so they read back, forward, refresh.
  for _, button in ipairs({
    { icon = "⭮", action = "refresh" },
    { icon = "⟶", action = "forward" },
    { icon = "⟵", action = "back" },
  }) do
    -- No face of their own, as Omarchy's buttons have none since 4.6: one in
    -- the bar's color shows as a box where the window isn't fully opaque.
    hl.plugin.hyprbars.add_button({
      bg_color = "rgba(00000000)",
      fg_color = colors.foreground,
      size = 20,
      icon = button.icon,
      action = "'" .. script .. "' %WINDOW% " .. button.action,
    })
  end
end

-- The address field (WebNav.qml) is drawn on a layer that spans the titlebar
-- from the window's left edge to its buttons, so a press there reaches the
-- field rather than the titlebar, which would otherwise start its window drag.
-- The field steps aside for as long as the button is held, and the window is
-- dragged from here instead: it follows the pointer once that has gone a few
-- pixels, a maximized one first going back to its own size under the pointer,
-- and a double click maximizes or restores it, as the titlebar does.
local FIELD_LAYER = "omarchy-web-nav"
local DRAG_EVERY = 8
local DRAG_THRESHOLD = 5
local DOUBLE_CLICK = 400

local drag = nil
local drag_timer = nil
-- The window last clicked once on its titlebar, until a second click would
-- no longer make a double click.
local last_click = nil
local click_generation = 0

-- The field's layer under the pointer, unless it has the keyboard: then the
-- field is being typed in, and a drag there selects text.
local function field_layer_at(cursor)
  for _, layer in ipairs(hl.get_layers({ namespace = FIELD_LAYER }) or {}) do
    if layer.mapped ~= false and cursor.x >= layer.x and cursor.x < layer.x + layer.w
      and cursor.y >= layer.y and cursor.y < layer.y + layer.h then
      return (layer.interactivity or 0) == 0 and layer or nil
    end
  end
  return nil
end

local function field_layer_typing()
  for _, layer in ipairs(hl.get_layers({ namespace = FIELD_LAYER }) or {}) do
    if (layer.interactivity or 0) ~= 0 then
      return true
    end
  end
  return false
end

local function set_no_anim(window, on)
  hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = on and "1" or "unset", window = window }))
end

local function drag_tick()
  if not drag then
    return
  end
  local window = hl.get_window("address:" .. drag.address)
  local cursor = hl.get_cursor_pos()
  if not window or not cursor or field_layer_typing() then
    if window and drag.moving then
      set_no_anim(window, false)
    end
    drag = nil
    return
  end

  if not drag.moving then
    if math.abs(cursor.x - drag.cursor.x) < DRAG_THRESHOLD and math.abs(cursor.y - drag.cursor.y) < DRAG_THRESHOLD then
      return
    end
    drag.moving = true
    set_no_anim(window, true)
    if (window.fullscreen or 0) == 1 then
      -- Back to its own size, with the pointer as far along the titlebar as
      -- it was along the maximized one.
      local share = (drag.cursor.x - window.at.x) / math.max(1, window.size.x)
      hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", window = window }))
      window = hl.get_window("address:" .. drag.address) or window
      drag.offset.x = math.floor(share * window.size.x)
    end
  end

  local x = math.floor(cursor.x - drag.offset.x)
  local y = math.floor(cursor.y - drag.offset.y)
  if x ~= window.at.x or y ~= window.at.y then
    hl.dispatch(hl.dsp.window.move({ x = x, y = y, relative = false, window = window }))
  end
end

local function pressed()
  local cursor = hl.get_cursor_pos()
  local window = hl.get_active_window()
  if not (cursor and window and field_layer_at(cursor)) then
    return
  end

  drag = {
    address = window.address,
    cursor = { x = cursor.x, y = cursor.y },
    offset = { x = cursor.x - window.at.x, y = cursor.y - window.at.y },
    moving = false,
  }
  if drag_timer then
    drag_timer:set_enabled(true)
  else
    drag_timer = hl.timer(drag_tick, { timeout = DRAG_EVERY, type = "repeat" })
  end
end

local function released()
  if drag_timer then
    drag_timer:set_enabled(false)
  end
  if not drag then
    return
  end
  drag_tick()
  local was = drag
  drag = nil

  local window = hl.get_window("address:" .. was.address)
  if not window then
    return
  end
  if was.moving then
    set_no_anim(window, false)
    last_click = nil
    return
  end

  -- A second click on the same titlebar soon after the first maximizes the
  -- window, or brings it back to its own size.
  if last_click == was.address then
    last_click = nil
    local action = (window.fullscreen or 0) == 1 and "unset" or "set"
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = action, window = window }))
    return
  end
  last_click = was.address
  click_generation = click_generation + 1
  local generation = click_generation
  hl.timer(function()
    if generation == click_generation then
      last_click = nil
    end
  end, { timeout = DOUBLE_CLICK, type = "oneshot" })
end

-- The left button is bound once, in floating-bounds.lua, which hands each
-- press and release on to the hooks given it.
function M.setup(plugin_dir, bounds)
  if bounds and bounds.on_press then
    table.insert(bounds.on_press, pressed)
    table.insert(bounds.on_release, released)
  end

  local script = plugin_dir .. "/web-nav"
  -- After the rest of the config, so Omarchy's own buttons come first.
  hl.timer(function()
    add_buttons(script)
  end, { timeout = 1, type = "oneshot" })
  -- A workspace that starts floating later loads the titlebar plugin then.
  hl.on("window.active", function()
    add_buttons(script)
  end)
end

return M
