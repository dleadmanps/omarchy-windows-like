-- A floating window's titlebar stays where it can be grabbed, as on Windows:
-- a window dropped with its titlebar under the top bar, or above the top of
-- the screen, slides down until all of it shows. The other edges are left
-- alone, so a window can still sit under the dock or partly off screen. And as
-- on Windows, one dropped with the pointer on the top bar, or in the top few
-- pixels of a screen without one, maximizes, and one dropped with the pointer
-- against the left or right edge of a screen fills that half of it, or that
-- quarter with the pointer in the top or bottom tenth of the edge, or in the
-- tenth at either end of the top bar or the bottom edge. A window
-- maximized there makes room, moving to the other half.
--
-- Both start off here: hypr/windows-like/setup.lua loads this and switches
-- each on as ~/.config/omarchy/windows-like.json says (title-bar, drag-snap).
--
-- Hyprland reports no end to a drag. A drag by the titlebar, which the client
-- runs itself, never reaches the mouse binds, but both kinds of drag make the
-- window active again as they start and as they end. So the focused window is
-- checked then, and on each left click: one that moved since the last check,
-- at the same size and with the pointer still on it, was just dropped there.
-- Keyboard moves and resizes do not count. A newly opened window is checked
-- on its own, as it settles.

local M = { keep_title_bar = false, drop_maximize = false }

local FLOATING_TAG = "omarchy-floating-workspace"
local SELF_FRAMED_TAG = "omarchy-self-framed"
-- A window kept at full size behind another one maximized over it, so the
-- dock hides for it as it would for a maximized one, until it is moved,
-- resized or maximized itself.
local BEHIND_TAG = require("windows-like.floating-marks").behind

-- The box each maximized window on a floating workspace has, by address (see
-- track_maximized below).
local maximized_boxes = {}

-- A tag a window rule adds is reported with a trailing "*".
local function tagged(window, name)
  for _, tag in ipairs(window.tags or {}) do
    if tag == name or tag == name .. "*" then
      return true
    end
  end

  return false
end

-- The size a window kept at full size behind a maximized one had before, by
-- address, for when it is maximized and restored itself. A reload starts this
-- file afresh while the window keeps its full size and tag, so the sizes are
-- also kept beside the Hyprland instance, whose window addresses they are.
local own_sizes = {}

-- The Hyprland instance's own runtime directory, for state that is only good
-- for its window addresses.
local function instance_dir()
  local runtime = os.getenv("XDG_RUNTIME_DIR")
  local signature = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
  if not runtime or runtime == "" or not signature or signature == "" then
    return nil
  end

  return runtime .. "/hypr/" .. signature
end

local function own_sizes_path()
  local dir = instance_dir()
  return dir and dir .. "/windows-like-own-sizes"
end

local function save_own_sizes()
  local path = own_sizes_path()
  local file = path and io.open(path, "w")
  if not file then
    return
  end

  for address, box in pairs(own_sizes) do
    file:write(string.format("%s %d %d %d %d\n", address, math.floor(box.x), math.floor(box.y),
      math.floor(box.width), math.floor(box.height)))
  end
  file:close()
end

local function set_own_size(address, box)
  if own_sizes[address] ~= box then
    own_sizes[address] = box
    save_own_sizes()
  end
end

-- Only the windows still kept behind, as they were before the reload.
local function load_own_sizes()
  local path = own_sizes_path()
  local file = path and io.open(path, "r")
  if not file then
    return
  end

  for line in file:lines() do
    local address, x, y, width, height = line:match("^(%S+) (%-?%d+) (%-?%d+) (%d+) (%d+)$")
    local window = address and hl.get_window("address:" .. address)
    if window and tagged(window, BEHIND_TAG) then
      own_sizes[address] = { x = tonumber(x), y = tonumber(y), width = tonumber(width), height = tonumber(height) }
    end
  end
  file:close()
end

load_own_sizes()

local function set_behind(window, on)
  hl.dispatch(hl.dsp.window.tag({ tag = (on and "+" or "-") .. BEHIND_TAG, window = window }))
end

-- A window snapped to a half is marked too, so the dock hides for it as for a
-- maximized one, until it is moved or resized. No Hyprland event follows a
-- tag, so the dock is asked to read its windows again.
local SNAPPED_TAG = require("windows-like.floating-marks").snapped

-- The zone each snapped window was put in, and on which screen, by address,
-- so the windows snapped beside it can be laid out again together.
local snap_zones = {}

-- Where the window being dragged was snapped as the drag began, if it was:
-- it loses the mark as it moves, but a window it lands on can swap into it.
local drag_from = nil

-- The window being dragged right now. It keeps its snapped mark until it is
-- dropped, where the drop decides what becomes of it and of the windows
-- snapped beside it, rather than losing it halfway.
local dragging = nil

-- Set further down: whether a window has a smallest size of its own, and the
-- windows still snapped on a screen sharing it again once one has left.
local min_size, share_again, learn_min_size

local function set_snapped(window, on)
  if not on then
    local spot = snap_zones[window.address]
    snap_zones[window.address] = nil
    -- A window that kept its smallest size had squeezed the ones beside it.
    local monitor = spot and spot.monitor or (window.monitor and window.monitor.id)
    if monitor and min_size and min_size(window) then
      share_again(monitor, window.address)
    end
  end
  hl.dispatch(hl.dsp.window.tag({ tag = (on and "+" or "-") .. SNAPPED_TAG, window = window }))
  hl.exec_cmd("omarchy-shell -q omarchy.dock refreshWindows")
end

-- Where the last snap put its window, so the next check does not take the
-- snap itself for the user moving or resizing it.
local snapped_box = nil

-- A snapped window can also be moved or resized from the keyboard, which no
-- click or focus change follows, so while any window is snapped its box is
-- read twice a second, and one that has changed loses the mark. The box is
-- taken once the snap has landed, so a window that cannot shrink that far
-- keeps its mark.
local KEEP_EVERY = 500
local snapped_frames = {}
local keeping = false

local function keep_tick()
  local frames = {}
  for _, window in ipairs(hl.get_windows({ tag = SNAPPED_TAG }) or {}) do
    local box = { x = window.at.x, y = window.at.y, width = window.size.x, height = window.size.y }
    local was = snapped_frames[window.address]
    if window.address == dragging then
      frames[window.address] = was or box
    elseif was and (was.x ~= box.x or was.y ~= box.y or was.width ~= box.width or was.height ~= box.height) then
      set_snapped(window, false)
    else
      frames[window.address] = box
    end
  end
  snapped_frames = frames
  keeping = next(frames) ~= nil
  if keeping then
    hl.timer(keep_tick, { timeout = KEEP_EVERY, type = "oneshot" })
  end
end

local function keep_snapped(window)
  if window then
    snapped_frames[window.address] = nil
  end
  if not keeping then
    keeping = true
    hl.timer(keep_tick, { timeout = KEEP_EVERY, type = "oneshot" })
  end
end

-- A monitor's box in the layout's logical coordinates, which window positions
-- and the reserved edges share. The odd transforms are the quarter turns.
local function logical_box(monitor)
  local width = monitor.width / monitor.scale
  local height = monitor.height / monitor.scale
  if (monitor.transform or 0) % 2 == 1 then
    width, height = height, width
  end

  return monitor.x, monitor.y, width, height
end

local function monitor_at(x, y)
  for _, monitor in ipairs(hl.get_monitors()) do
    if monitor.scale and monitor.scale > 0 then
      local mx, my, width, height = logical_box(monitor)
      if x >= mx and x < mx + width and y >= my and y < my + height then
        return monitor
      end
    end
  end

  return nil
end

-- Where the top bar ends, or the top of the screen without one.
local function top_edge(monitor)
  return monitor.y + ((monitor.reserved or {}).top or 0)
end

-- Floating workspaces draw a titlebar above the window itself, unless the app
-- draws its own header (see the hyprbars rules in workspace-modes.lua).
local function titlebar_height(window)
  if tagged(window, SELF_FRAMED_TAG) or not (hl.plugin and hl.plugin.hyprbars) then
    return 0
  end

  return hl.get_config("plugin.hyprbars.bar_height") or 0
end

-- The top of what is drawn for the window: its titlebar and the border above.
local function frame_top(window)
  local border = hl.get_config("general.border_size") or 0
  return window.at.y - titlebar_height(window) - border
end

-- Only windows on a floating workspace: tiled, fullscreen and maximized ones
-- are placed by the layout, and the scratchpad's special workspace by its own
-- rules.
local function managed(window)
  return window and window.floating and (window.fullscreen or 0) == 0
    and window.workspace and window.workspace.id >= 1
    and tagged(window, FLOATING_TAG)
end

-- Moves a window whose titlebar is out of reach down to just below the top bar
-- of the screen it is on, and answers the new position, or nil if it was fine.
local function keep_title_bar_visible(window)
  if not managed(window) then
    return nil
  end

  -- With its middle off every screen, above them or pushed out to the side,
  -- it is measured against the screen it belongs to, so a sideways drag
  -- with the titlebar in reach leaves it where it is.
  local top = frame_top(window)
  local monitor = monitor_at(window.at.x + window.size.x / 2, top) or window.monitor
  if not monitor or not monitor.y or top >= top_edge(monitor) then
    return nil
  end

  local y = math.floor(top_edge(monitor) + window.at.y - top)
  hl.dispatch(hl.dsp.window.move({ x = math.floor(window.at.x), y = y, relative = false, window = window }))
  return y
end

-- How close to a screen's left or right edge the pointer has to be to snap a
-- window to that half.
local SIDE_MARGIN = 12

-- The share of an edge, from each end, that snaps to a quarter: of a side
-- edge rather than a half, of the top edge rather than maximizing, and of
-- the bottom edge, which snaps nothing in between.
local CORNER_SHARE = 0.10

-- The snap zones against each side: the half, and its top and bottom quarters.
local function side_of(zone)
  return zone and zone:match("left$") or zone and zone:match("right$")
end

-- What a window fills in each snap zone, frame included, against its screen:
-- all that the bars leave of it to maximize, its left or right half, or one
-- of their quarters ("top-left", "bottom-right" and so on).
--
-- `split` moves the lines between them: `x` is where the left zones end,
-- and `y[side]` where the top quarter ends on that side, both measured from
-- the top-left of what the bars leave. Without it they are halfway.
local function snap_frame(monitor, zone, split)
  local _, _, width, height = logical_box(monitor)
  local reserved = monitor.reserved or {}
  local left, top = reserved.left or 0, reserved.top or 0
  local box = { x = left, y = top, width = width - left - (reserved.right or 0), height = height - top - (reserved.bottom or 0) }
  local side = side_of(zone)
  local across = split and split.x or math.floor(box.width / 2)
  if side == "left" then
    box.width = across
  elseif side == "right" then
    box.x, box.width = box.x + across, box.width - across
  end
  local down = split and split.y and split.y[side] or math.floor(box.height / 2)
  if zone and zone:match("^top%-") then
    box.height = down
  elseif zone and zone:match("^bottom%-") then
    box.y, box.height = box.y + down, box.height - down
  end

  return box
end

-- The half or quarter against a side, by where on that screen's edge the
-- pointer is.
local function edge_zone(monitor, side, y)
  local _, my, _, height = logical_box(monitor)
  local along = (y - my) / height
  if along < CORNER_SHARE then
    return "top-" .. side
  elseif along >= 1 - CORNER_SHARE then
    return "bottom-" .. side
  end
  return side
end

-- The screen that continues from this one across its left or right side, at
-- the pointer's height, if any.
local function screen_beyond(monitor, side, y)
  local mx, _, width = logical_box(monitor)
  local edge = side == "left" and mx or mx + width
  for _, other in ipairs(hl.get_monitors()) do
    if other.id ~= monitor.id and other.scale and other.scale > 0 then
      local ox, oy, owidth, oheight = logical_box(other)
      local touching = (side == "left" and ox + owidth == edge) or (side == "right" and ox == edge)
      if touching and y >= oy and y < oy + oheight then
        return other
      end
    end
  end

  return nil
end

-- The side whose snap margin the pointer is in, on the screen under it.
local function side_at(monitor, cursor)
  local mx, _, width = logical_box(monitor)
  if cursor.x < mx + SIDE_MARGIN then
    return "left"
  elseif cursor.x >= mx + width - SIDE_MARGIN then
    return "right"
  end

  return nil
end

-- Where a drop would land, as a zone and the screen it is on: "maximize" on
-- the top bar of the screen the window belongs to, or "left" or "right"
-- against an edge, "top-left" and the like near the ends of a side edge, or
-- of the top bar or bottom edge (see CORNER_SHARE); nil to keep the window's size. A
-- window dropped only partly under the bar, with the pointer below it, keeps
-- its size.
--
-- Where two screens meet, the pointer crosses the margins on both sides of the
-- edge before it is through, so both belong to the screen it came from: a
-- window pulled to the left edge of the right screen snaps there even when
-- the pointer overshoots into the screen beside it, or when most of the window
-- already hangs over that screen. `home` is the id of the screen the pointer
-- was last on outside such margins.
local function snap_target(window, cursor, home)
  local monitor = monitor_at(cursor.x, cursor.y)
  if not monitor then
    return nil
  end

  local side = side_at(monitor, cursor)
  if not side then
    local mx, my, width, height = logical_box(monitor)
    local along = (cursor.x - mx) / width
    local corner = along < CORNER_SHARE and "left" or along >= 1 - CORNER_SHARE and "right" or nil
    if cursor.y < math.max(top_edge(monitor), monitor.y + 8) and window.monitor and monitor.id == window.monitor.id then
      return corner and "top-" .. corner or "maximize", monitor
    end
    if corner and cursor.y >= my + height - SIDE_MARGIN then
      return "bottom-" .. corner, monitor
    end
    return nil
  end

  local beyond = screen_beyond(monitor, side, cursor.y)
  if beyond and home == beyond.id then
    local other = side == "left" and "right" or "left"
    return edge_zone(beyond, other, cursor.y), beyond
  end

  return edge_zone(monitor, side, cursor.y), monitor
end

-- The screen the pointer is on, unless it is in the margins of an edge shared
-- with another screen, where it is still on its way from one to the other.
local function home_at(cursor)
  local monitor = monitor_at(cursor.x, cursor.y)
  if not monitor then
    return nil
  end

  local side = side_at(monitor, cursor)
  if side and screen_beyond(monitor, side, cursor.y) then
    return nil
  end

  return monitor.id
end

-- The smallest size an X11 app (through XWayland) says it can draw at, by
-- address. Hyprland neither reports nor enforces it, so an app such as Spotify
-- (800 by 600) given less draws at its minimum anyway and is cut off. Read
-- from the app's WM_NORMAL_HINTS once per window, false when it names none.
-- X is never waited on here: the plugin's x11-min-size script reads the hints
-- in the background, bounded in time and work, into a file of its own, and a
-- window snapped before it answers (or when it fails) snaps without the hint.
local min_sizes = {}
-- The windows whose lookup has been started, by address.
local min_size_lookups = {}
local MIN_SIZE_TIMEOUT = 2

-- The smallest size Hyprland has been seen to hold a window at, by address.
-- Since Hyprland 0.57 a Wayland app's own minimum is enforced, the window
-- growing about its centre past the edges of a zone too small for it, but
-- Hyprland's Lua has no field for it, so it is learnt from a snap that did not
-- fit (see fill_zone).
local learned_sizes = {}

local function larger(a, b)
  if not a then return b end
  if not b then return a end
  return { width = math.max(a.width, b.width), height = math.max(a.height, b.height) }
end

local x11_min_size, start_min_size_lookup

local function min_size_path(address)
  local dir = instance_dir()
  return dir and dir .. "/windows-like-min-size-" .. address:gsub("[^%w]", "")
end

local function shell_quote(text)
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

-- Starts the lookup once per window, and reads its answer when it should have
-- one, laying out again a window already snapped too small for it.
local MIN_SIZE_CHECKS = { 300, (MIN_SIZE_TIMEOUT * 1000) + 200 }

start_min_size_lookup = function(window)
  local address = window.address
  local path = min_size_path(address)
  if min_size_lookups[address] or not (path and M.plugin_dir and window.xwayland and window.pid) then
    return
  end

  min_size_lookups[address] = true
  hl.exec_cmd("timeout " .. MIN_SIZE_TIMEOUT .. " " .. shell_quote(M.plugin_dir .. "/x11-min-size") .. " "
    .. math.floor(window.pid) .. " " .. shell_quote(path))

  for _, after in ipairs(MIN_SIZE_CHECKS) do
    hl.timer(function()
      local now = hl.get_window("address:" .. address)
      if not now or min_sizes[address] ~= nil then
        return
      end
      local least = x11_min_size(now)
      local spot = snap_zones[address]
      if least and spot and share_again then
        share_again(spot.monitor)
      end
    end, { timeout = after, type = "oneshot" })
  end
end

x11_min_size = function(window)
  if not (window.xwayland and window.pid) then
    return nil
  end

  local known = min_sizes[window.address]
  if known ~= nil then
    return known or nil
  end

  local path = min_size_path(window.address)
  local file = path and io.open(path, "r")
  if not file then
    start_min_size_lookup(window)
    return nil
  end

  local found = false
  local width, height = (file:read("*l") or ""):match("^(%d+) (%d+)$")
  file:close()
  if width then
    -- X11 apps count physical pixels when XWayland is not scaled.
    local scale = 1
    if hl.get_config("xwayland.force_zero_scaling") and window.monitor and (window.monitor.scale or 0) > 0 then
      scale = window.monitor.scale
    end
    found = { width = math.ceil(tonumber(width) / scale), height = math.ceil(tonumber(height) / scale) }
  end

  min_sizes[window.address] = found
  return found or nil
end

min_size = function(window)
  return larger(x11_min_size(window), learned_sizes[window.address])
end

-- Asked as an X11 window opens, so the answer is there by its first snap.
hl.on("window.open", function(window)
  if window and window.address and window.xwayland then
    start_min_size_lookup(window)
  end
end)

hl.on("window.close", function(window)
  if not window then
    return
  end

  local spot = snap_zones[window.address]
  local squeezed = min_sizes[window.address] or learned_sizes[window.address]
  min_sizes[window.address] = nil
  if min_size_lookups[window.address] then
    min_size_lookups[window.address] = nil
    local path = min_size_path(window.address)
    if path then
      os.remove(path)
    end
  end
  learned_sizes[window.address] = nil
  snap_zones[window.address] = nil
  if spot and squeezed and share_again then
    share_again(spot.monitor, window.address)
  end
end)

-- The frame a window gets in a snap zone, titlebar and border included,
-- against its screen. As on Windows, a window that cannot shrink to the zone
-- keeps its smallest size, against the edge it was snapped to, and reaches
-- over the zone beside it.
local function zone_frame(window, monitor, zone, split)
  local frame = snap_frame(monitor, zone, split)
  local least = min_size(window)
  if not least then
    return frame
  end

  local border = hl.get_config("general.border_size") or 0
  local width = least.width + 2 * border
  if width > frame.width then
    if side_of(zone) == "right" then
      frame.x = frame.x + frame.width - width
    end
    frame.width = width
  end
  local height = least.height + titlebar_height(window) + 2 * border
  if height > frame.height then
    if zone and zone:match("^bottom%-") then
      frame.y = frame.y + frame.height - height
    end
    frame.height = height
  end

  return frame
end

-- A window Hyprland would not shrink to its box comes out larger a moment
-- later, grown about its centre and so over the screen's edge or the top bar.
-- That size is then its smallest, and the windows snapped on the screen are
-- laid out again around it, against the edge it was snapped to. Done only
-- when the size learnt grows, so it settles.
local LEARN_AFTER = 150

learn_min_size = function(window, monitor, zone, box)
  local address = window.address
  hl.timer(function()
    local now = hl.get_window("address:" .. address)
    local spot = snap_zones[address]
    if not (now and spot and spot.zone == zone and spot.monitor == monitor.id) then
      return
    end
    if now.size.x <= box.width + 1 and now.size.y <= box.height + 1 then
      return
    end

    local was = learned_sizes[address]
    local seen = larger(was, { width = math.max(now.size.x, box.width), height = math.max(now.size.y, box.height) })
    if was and seen.width == was.width and seen.height == was.height then
      return
    end
    learned_sizes[address] = seen
    share_again(monitor.id)
  end, { timeout = LEARN_AFTER, type = "oneshot" })
end

-- Puts a window's frame in its box in a snap zone (zone_frame), titlebar and
-- border inside it, marks it snapped, and answers the window's own box there.
local function fill_zone(window, monitor, zone, split)
  local frame = zone_frame(window, monitor, zone, split)
  local border = hl.get_config("general.border_size") or 0
  local bar = titlebar_height(window)
  local box = {
    x = math.floor(monitor.x + frame.x + border),
    y = math.floor(monitor.y + frame.y + bar + border),
    width = math.floor(frame.width - 2 * border),
    height = math.floor(frame.height - bar - 2 * border),
  }
  hl.dispatch(hl.dsp.window.resize({ x = box.width, y = box.height, relative = false, window = window }))
  hl.dispatch(hl.dsp.window.move({ x = box.x, y = box.y, relative = false, window = window }))
  if not tagged(window, SNAPPED_TAG) then
    set_snapped(window, true)
  end
  snap_zones[window.address] = { zone = zone, monitor = monitor.id }
  keep_snapped(window)
  learn_min_size(window, monitor, zone, box)
  return box
end

-- A reload forgets the zones while windows keep the snapped mark, so for one
-- without a zone it is read back from where the window sits on the screen.
local function zone_of(window, monitor)
  local spot = snap_zones[window.address]
  if spot then
    return spot.monitor == monitor.id and spot.zone or nil
  end
  if not (window.monitor and window.monitor.id == monitor.id) then
    return nil
  end

  local area = snap_frame(monitor, nil)
  local middle_x = window.at.x + window.size.x / 2 - monitor.x - area.x
  local side = middle_x < area.width / 2 and "left" or "right"
  if window.size.y >= area.height * 0.75 then
    return side
  end
  local middle_y = window.at.y + window.size.y / 2 - monitor.y - area.y
  return (middle_y < area.height / 2 and "top-" or "bottom-") .. side
end

-- Whether two snap zones cover any of the same part of the screen: on the same
-- side, unless they are its top and bottom quarters.
local function zones_overlap(a, b)
  if side_of(a) ~= side_of(b) then
    return false
  end
  local a_row, b_row = a:match("^(%a+)%-"), b:match("^(%a+)%-")
  return not (a_row and b_row and a_row ~= b_row)
end

-- The same zone on the other side of the screen.
local function mirrored(zone)
  local side = side_of(zone)
  return (zone:gsub(side .. "$", side == "left" and "right" or "left"))
end

-- Where a snapped window in the way of a new snap can go, best first: a half
-- that a quarter lands on keeps the other quarter of its side; then the zone
-- the dragged window came from, so the two swap; then the same zone across
-- the screen.
local function out_of_the_way(zone, leader_zone, leader_from)
  local places = {}
  local side = side_of(zone)
  local leader_row = leader_zone:match("^(%a+)%-")
  if not zone:match("^%a+%-") and leader_row and side_of(leader_zone) == side then
    table.insert(places, (leader_row == "top" and "bottom-" or "top-") .. side)
  end
  if leader_from and leader_from ~= zone then
    table.insert(places, leader_from)
  end
  table.insert(places, mirrored(zone))
  return places
end

-- The windows snapped on a screen's workspace share it, as on Windows: one
-- that cannot shrink to its half or quarter keeps its smallest size, and the
-- line beside it moves over so the windows snapped next to it fill what is
-- left rather than sitting under it. Where two such windows cannot both fit,
-- the one snapped last, the leader (going to `leader_zone`), keeps its size.
-- A window already in the leader's way moves out of it (out_of_the_way),
-- when nothing else is snapped where it goes.
--
-- Answers the windows in the order they are laid out, and where the lines
-- between the zones fall (see snap_frame). `skip` is one that has just left.
local function plan_shares(monitor, leader, leader_zone, skip)
  local workspace = monitor.active_workspace
  local snapped = {}
  for _, window in ipairs(workspace and hl.get_workspace_windows(tostring(workspace.id)) or {}) do
    local other = window.address ~= skip and not (leader and window.address == leader.address)
    local zone = other and tagged(window, SNAPPED_TAG) and zone_of(window, monitor)
    if zone then
      table.insert(snapped, { window = window, zone = zone })
    end
  end
  if leader and side_of(leader_zone) then
    -- Where the drag began, as by the drop the window is already recorded
    -- in the zone it is landing in.
    local from = snap_zones[leader.address]
    if drag_from and drag_from.address == leader.address then
      from = drag_from.spot
    end
    from = from and from.monitor == monitor.id and from.zone or nil
    local taken = {}
    for _, entry in ipairs(snapped) do
      taken[entry.zone] = true
    end
    for _, entry in ipairs(snapped) do
      if zones_overlap(entry.zone, leader_zone) then
        for _, place in ipairs(out_of_the_way(entry.zone, leader_zone, from)) do
          local free = not zones_overlap(place, leader_zone)
          for zone in pairs(taken) do
            if zone ~= entry.zone and zones_overlap(zone, place) then
              free = false
            end
          end
          if free then
            taken[entry.zone], taken[place] = nil, true
            entry.zone = place
            break
          end
        end
      end
    end
  end

  -- Last, so its size is the one kept.
  if leader then
    table.insert(snapped, { window = leader, zone = leader_zone })
  end

  local area = snap_frame(monitor, nil)
  local border = hl.get_config("general.border_size") or 0
  local split = { x = math.floor(area.width / 2), y = {} }
  for _, side in ipairs({ "left", "right" }) do
    split.y[side] = math.floor(area.height / 2)
  end

  -- The frame each window needs, titlebar and border included.
  for _, entry in ipairs(snapped) do
    local least = min_size(entry.window)
    local side = side_of(entry.zone)
    if least and side then
      local width = least.width + 2 * border
      if side == "left" and width > split.x then
        split.x = width
      elseif side == "right" and width > area.width - split.x then
        split.x = area.width - width
      end

      local height = least.height + titlebar_height(entry.window) + 2 * border
      if entry.zone:match("^top%-") and height > split.y[side] then
        split.y[side] = height
      elseif entry.zone:match("^bottom%-") and height > area.height - split.y[side] then
        split.y[side] = area.height - height
      end
    end
  end
  split.x = math.max(0, math.min(area.width, split.x))
  for side, down in pairs(split.y) do
    split.y[side] = math.max(0, math.min(area.height, down))
  end

  return snapped, split
end

-- Lays the windows snapped on a screen out together (plan_shares), and
-- answers the leader's box. Without a leader, they are only laid out again.
local function share_screen(monitor, leader, skip)
  local spot = leader and snap_zones[leader.address]
  local snapped, split = plan_shares(monitor, leader, spot and spot.zone, skip)
  local box = nil
  for _, entry in ipairs(snapped) do
    box = fill_zone(entry.window, monitor, entry.zone, split)
  end
  return box
end

-- Once Hyprland is done with the window that left: dropped somewhere else,
-- it may be snapped again by then, and is laid out with the rest.
share_again = function(monitor_id, skip)
  hl.timer(function()
    for _, monitor in ipairs(hl.get_monitors()) do
      if monitor.id == monitor_id then
        share_screen(monitor, nil, not snap_zones[skip] and skip or nil)
      end
    end
  end, { timeout = 1, type = "oneshot" })
end

-- As on Windows, a window snapped beside one that fills the screen, maximized
-- or kept at full size behind a maximized one, shares the screen with it: that
-- window takes the other half.
local function make_room(window, monitor, zone)
  local workspace = monitor.active_workspace
  if not workspace then
    return
  end

  local other_side = side_of(zone) == "left" and "right" or "left"
  for _, other in ipairs(hl.get_workspace_windows(tostring(workspace.id)) or {}) do
    local maximized = (other.fullscreen or 0) == 1
    if other.address ~= window.address and tagged(other, FLOATING_TAG)
      and (maximized or tagged(other, BEHIND_TAG)) then
      -- Forgotten first, so leaving the maximized state does not put it back
      -- at the size it had before (track_maximized).
      maximized_boxes[other.address] = nil
      set_own_size(other.address, nil)
      if maximized then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "unset", window = other }))
      end
      if tagged(other, BEHIND_TAG) then
        set_behind(other, false)
      end
      fill_zone(other, monitor, other_side)
    end
  end
end

-- Snaps a window to a half or a quarter.
local function snap_to_half(window, monitor, zone)
  -- Hyprland puts a dropped window on the screen most of it covers, which
  -- need not be the one it snaps on.
  local workspace = monitor.active_workspace
  if workspace and window.monitor and window.monitor.id ~= monitor.id then
    hl.dispatch(hl.dsp.window.move({ workspace = tostring(workspace.id), follow = false, window = window }))
  end

  make_room(window, monitor, zone)
  snap_zones[window.address] = { zone = zone, monitor = monitor.id }
  snapped_box = share_screen(monitor, window)
  -- Kept above the window that made room.
  hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = window }))
  return snapped_box.y
end

local function settle(window, cursor, home)
  local zone, monitor = nil, nil
  if M.drop_maximize then
    zone, monitor = snap_target(window, cursor, home)
  end
  if zone == "maximize" then
    -- Brought into reach first, so leaving the maximized state later restores
    -- a window whose titlebar can still be grabbed.
    local y = keep_title_bar_visible(window)
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "set", window = window }))
    return y
  elseif zone then
    return snap_to_half(window, monitor, zone)
  end

  if M.keep_title_bar then
    return keep_title_bar_visible(window)
  end

  return nil
end

local function pointer_on(window, cursor)
  return cursor.x >= window.at.x and cursor.x <= window.at.x + window.size.x
    and cursor.y >= frame_top(window) and cursor.y <= window.at.y + window.size.y
end

-- Omarchy's titlebars (0.7 and on) end a titlebar drag by pushing a window
-- whose titlebar went under the top bar back down to just below it, before
-- the drop is checked here. The pointer is then on the top bar above the
-- window rather than on it, which still counts as dropped on the window.
local function pointer_on_dropped(window, cursor)
  if pointer_on(window, cursor) then
    return true
  end

  local monitor = monitor_at(cursor.x, cursor.y)
  local top = frame_top(window)
  return monitor ~= nil
    and cursor.x >= window.at.x and cursor.x <= window.at.x + window.size.x
    and cursor.y < top and cursor.y >= monitor.y
    and math.abs(top - top_edge(monitor)) <= 1
end

-- While a window is dragged with the pointer on the top bar, the shell shows
-- the box it will fill if dropped there (shell/plugins/window-snap), growing
-- out of the window's own frame, as Windows does when snapping. Hyprland has
-- no event for a drag going on, so from the moment a window is taken up the
-- pointer is read every 30ms, until the window has stood still for a while.
-- The shell is told only when the answer changes.
local SNAP_PREVIEW = "omarchy-shell -q dleadmanps.windows-like "
local WATCH_EVERY = 30
local WATCH_IDLE_TICKS = 40
-- A window standing still may be a drag paused over it. While the left
-- button is known to be down it is read four times a second for as long as it
-- is held, so a drag that carries on gets its preview back. A press the
-- titlebar takes never reaches the binds below, so one with the pointer on it
-- is otherwise read that way for up to 30 seconds more.
local WATCH_PAUSED_EVERY = 250
local WATCH_PAUSED_TICKS = 120
local button_held = false
local preview_zone = nil
local preview_monitor = nil
local watch = nil
local watch_generation = 0

local function box_json(box)
  return string.format('{"x":%d,"y":%d,"width":%d,"height":%d}',
    math.floor(box.x), math.floor(box.y), math.floor(box.width), math.floor(box.height))
end

-- The window's frame, titlebar and border included, against its screen.
local function frame_box(window, monitor)
  local border = hl.get_config("general.border_size") or 0
  local top = frame_top(window)
  return {
    x = window.at.x - border - monitor.x,
    y = top - monitor.y,
    width = window.size.x + 2 * border,
    height = window.at.y + window.size.y + border - top,
  }
end

-- The windows already snapped on the screen that moved over while the
-- preview showed a drop beside them, with the box each had before, by
-- address. They go back unless the drop happens.
local made_room = {}

local function move_window(window, box)
  hl.dispatch(hl.dsp.window.resize({ x = math.floor(box.width), y = math.floor(box.height), relative = false, window = window }))
  hl.dispatch(hl.dsp.window.move({ x = math.floor(box.x), y = math.floor(box.y), relative = false, window = window }))
  -- Moved by the plugin, so it keeps its snapped mark.
  keep_snapped(window)
end

local function give_back_room()
  for address, box in pairs(made_room) do
    local window = hl.get_window("address:" .. address)
    if window then
      move_window(window, box)
    end
  end
  made_room = {}
end

-- Shows what a drop there would really do: the box the window gets beside the
-- windows already snapped on that screen, at its smallest size when it cannot
-- shrink to the zone, with those windows moving over to their own boxes as
-- they will once it lands.
local function show_preview(window, monitor, zone)
  give_back_room()
  preview_zone, preview_monitor = zone, monitor.id

  local to = snap_frame(monitor, zone)
  if side_of(zone) then
    local snapped, split = plan_shares(monitor, window, zone)
    to = zone_frame(window, monitor, zone, split)
    local border = hl.get_config("general.border_size") or 0
    for _, entry in ipairs(snapped) do
      local other = entry.window
      if other.address ~= window.address then
        local frame = zone_frame(other, monitor, entry.zone, split)
        local bar = titlebar_height(other)
        local box = {
          x = math.floor(monitor.x + frame.x + border),
          y = math.floor(monitor.y + frame.y + bar + border),
          width = math.floor(frame.width - 2 * border),
          height = math.floor(frame.height - bar - 2 * border),
        }
        if box.x ~= other.at.x or box.y ~= other.at.y or box.width ~= other.size.x or box.height ~= other.size.y then
          made_room[other.address] = { x = other.at.x, y = other.at.y, width = other.size.x, height = other.size.y }
          move_window(other, box)
        end
      end
    end
  end

  local payload = string.format('{"monitor":"%s","from":%s,"to":%s}',
    tostring(monitor.name), box_json(frame_box(window, monitor)), box_json(to))
  hl.exec_cmd(SNAP_PREVIEW .. "show '" .. payload .. "'")
end

-- `keep` leaves the windows that moved over where they are, for a drop that
-- is about to land in the zone shown.
local function hide_preview(keep)
  if not keep then
    give_back_room()
  end
  if preview_zone then
    preview_zone, preview_monitor = nil, nil
    hl.exec_cmd(SNAP_PREVIEW .. "hide")
  end
end

local function watch_tick(generation)
  if generation ~= watch_generation then
    return
  end

  local window = hl.get_active_window()
  local cursor = hl.get_cursor_pos()
  if not (M.drop_maximize and watch and managed(window) and window.address == watch.address and cursor) then
    hide_preview()
    watch, dragging = nil, nil
    return
  end

  watch.home = home_at(cursor) or watch.home
  if window.at.x ~= watch.x or window.at.y ~= watch.y then
    watch.x, watch.y, watch.idle, watch.dragged = window.at.x, window.at.y, 0, true
    dragging = watch.address
  else
    watch.idle = watch.idle + 1
  end

  local wanted, target = nil, nil
  if watch.dragged and pointer_on(window, cursor) then
    wanted, target = snap_target(window, cursor, watch.home)
  end
  if wanted and (wanted ~= preview_zone or target.id ~= preview_monitor) then
    show_preview(window, target, wanted)
  elseif not wanted then
    hide_preview()
  end

  local every = WATCH_EVERY
  if not wanted and watch.idle >= WATCH_IDLE_TICKS then
    local gone = watch.idle >= WATCH_IDLE_TICKS + WATCH_PAUSED_TICKS or not pointer_on(window, cursor)
    if gone and not button_held then
      watch, dragging = nil, nil
      return
    end
    every = WATCH_PAUSED_EVERY
  end

  hl.timer(function()
    watch_tick(generation)
  end, { timeout = every, type = "oneshot" })
end

-- A drag starts by making the window active, or with the left button going
-- down on it; either starts the watch over, which also ends any before it.
local function start_watch()
  watch_generation = watch_generation + 1
  dragging = nil
  local window = hl.get_active_window()
  if not (M.drop_maximize and managed(window)) then
    hide_preview()
    watch = nil
    return
  end

  local cursor = hl.get_cursor_pos()
  drag_from = { address = window.address, spot = snap_zones[window.address] }
  watch = { address = window.address, x = window.at.x, y = window.at.y, idle = 0, dragged = false,
    home = cursor and home_at(cursor) or (window.monitor and window.monitor.id) }
  local generation = watch_generation
  hl.timer(function()
    watch_tick(generation)
  end, { timeout = WATCH_EVERY, type = "oneshot" })
end

local last = nil

local function check()
  local window = hl.get_active_window()
  if not managed(window) then
    last = nil
    return
  end

  local was = last
  last = { address = window.address, x = window.at.x, y = window.at.y, width = window.size.x, height = window.size.y }
  if not was or was.address ~= window.address then
    return
  end

  local moved = was.x ~= window.at.x or was.y ~= window.at.y
  local resized = was.width ~= window.size.x or was.height ~= window.size.y
  -- Moved or resized, it is an ordinary window again, and the size it had
  -- before is no longer the one to go back to.
  if (moved or resized) and tagged(window, BEHIND_TAG) then
    set_behind(window, false)
    set_own_size(window.address, nil)
  end
  if (moved or resized) and tagged(window, SNAPPED_TAG) then
    set_snapped(window, false)
  end
  local cursor = hl.get_cursor_pos()
  if not moved or resized or not cursor or not pointer_on_dropped(window, cursor) then
    return
  end

  -- Dropped: whatever the preview showed has happened now, or will not.
  hide_preview(true)

  -- Remember where the window was put, so the next check does not take the
  -- correction itself for another drop.
  snapped_box = nil
  local y = settle(window, cursor, watch and watch.address == window.address and watch.home or nil)
  -- Snapped, the windows beside it are where the snap lays them out;
  -- otherwise they go back to the boxes they had.
  if snapped_box then
    made_room = {}
  else
    give_back_room()
  end
  if snapped_box then
    last.x, last.y, last.width, last.height = snapped_box.x, snapped_box.y, snapped_box.width, snapped_box.height
  elseif y then
    last.y = y
  end
end

-- Read once Hyprland has finished with the event, so the window is where it
-- landed and the click has focused it.
local function check_soon()
  hl.timer(function()
    check()
    start_watch()
  end, { timeout = 1, type = "oneshot" })
end

hl.on("window.active", check_soon)

-- A window opening on a floating workspace is placed by the app or centered by
-- Hyprland, and one taller than the screen then opens with its titlebar under
-- the top bar or above the screen. It is brought into reach the same way, and
-- one brought down that would then run past the bottom of the screen loses
-- that much height. Apps such as Steam settle on their size a moment after
-- they open, so a new window is read again for a few seconds, until the user
-- takes it: a click on it, or a move that was not ours. A window whose
-- titlebar is already in reach is left as it is, however far down it goes.
local OPEN_EVERY = 250
local OPEN_TICKS = 20

-- The windows still being watched, by address, with where each was last left.
local settling = {}

local function fit_opened(window)
  local y = keep_title_bar_visible(window)
  local monitor = window.monitor
  if not y or not monitor or not monitor.scale or monitor.scale <= 0 then
    return y, window.size.y
  end

  local _, my, _, height = logical_box(monitor)
  local border = hl.get_config("general.border_size") or 0
  local room = math.floor(my + height - ((monitor.reserved or {}).bottom or 0) - border - y)
  if window.size.y > room and room > 0 then
    hl.dispatch(hl.dsp.window.resize({ x = math.floor(window.size.x), y = room, relative = false, window = window }))
    return y, room
  end

  return y, window.size.y
end

local function watch_opened(address, ticks)
  local seen = settling[address]
  local window = hl.get_window("address:" .. address)
  if not (seen and M.keep_title_bar and managed(window)) then
    settling[address] = nil
    return
  end

  -- Moved at the same size since the last read, it was moved by the user.
  local same_size = seen.width == window.size.x and seen.height == window.size.y
  if seen.x and same_size and (seen.x ~= window.at.x or seen.y ~= window.at.y) then
    settling[address] = nil
    return
  end

  local y, height = fit_opened(window)
  settling[address] = { x = window.at.x, y = y or window.at.y, width = window.size.x, height = height }
  -- So the next check does not take the correction for a drop.
  if y and last and last.address == address then
    last.y = y
  end

  if ticks <= 1 then
    settling[address] = nil
  else
    hl.timer(function()
      watch_opened(address, ticks - 1)
    end, { timeout = OPEN_EVERY, type = "oneshot" })
  end
end

hl.on("window.open", function(window)
  if not (M.keep_title_bar and window and window.address) then
    return
  end

  -- Read once the workspace mode has tagged and placed it.
  settling[window.address] = {}
  hl.timer(function()
    watch_opened(window.address, OPEN_TICKS)
  end, { timeout = 1, type = "oneshot" })
end)

-- Hyprland keeps one maximized window per workspace, and maximizing a second
-- one takes the state from the first, which drops back to its own size behind
-- it. As on Windows, a window another one is maximized over keeps its full
-- size instead: it is given the maximized box as a plain floating window, and
-- the size it had before is kept for when it is maximized and restored again.
-- A window un-maximized by Omarchy because another one opened is not covered,
-- as nothing is maximized over it then.
local function place(window, box)
  hl.dispatch(hl.dsp.window.resize({ x = math.floor(box.width), y = math.floor(box.height), relative = false, window = window }))
  hl.dispatch(hl.dsp.window.move({ x = math.floor(box.x), y = math.floor(box.y), relative = false, window = window }))
end

local function box_of(window)
  return { x = window.at.x, y = window.at.y, width = window.size.x, height = window.size.y }
end

local function track_maximized(workspace_id)
  local windows = hl.get_workspace_windows(tostring(workspace_id)) or {}
  local holder = nil
  for _, window in ipairs(windows) do
    if (window.fullscreen or 0) >= 1 then
      holder = window
    end
  end

  for _, window in ipairs(windows) do
    local fullscreen = window.fullscreen or 0
    local was = maximized_boxes[window.address]

    if fullscreen == 1 and tagged(window, FLOATING_TAG) then
      maximized_boxes[window.address] = box_of(window)
      if tagged(window, BEHIND_TAG) then
        set_behind(window, false)
      end
    elseif fullscreen == 0 and was then
      maximized_boxes[window.address] = nil

      if M.drop_maximize and holder and holder.address ~= window.address then
        -- A maximized window on a floating workspace keeps its titlebar, so
        -- its box already clears the top bar. Only a box that would put the
        -- titlebar under the bar is brought down, losing that much height.
        local monitor = window.monitor
        local lowest = monitor and monitor.y
          and top_edge(monitor) + titlebar_height(window) + (hl.get_config("general.border_size") or 0)
        local drop = lowest and math.max(0, lowest - was.y) or 0
        -- Handed over again, it is at the full size it was given last time:
        -- the size from before the first hand-over is still the one to keep.
        set_own_size(window.address, own_sizes[window.address] or box_of(window))
        place(window, { x = was.x, y = was.y + drop, width = was.width, height = was.height - drop })
        set_behind(window, true)
      elseif own_sizes[window.address] then
        place(window, own_sizes[window.address])
        set_own_size(window.address, nil)
      end
    end
  end
end

-- Omarchy brings a maximized window back to its own size when another window
-- opens on its workspace, so the two can share it. A window the same app
-- opens, such as one of the menus and tooltips Steam opens as windows of their
-- own, is part of it rather than another window to share with, so the app is
-- maximized again at once. Read as the window opens, before the fullscreen
-- event clears the record of what was maximized.
--
-- Better still, it is not brought back to its own size at all: Steam opens a
-- window for each hover popup, and a round trip through its own size on every
-- one flickers. Omarchy asks for the un-maximize as the new window opens, so a
-- request to un-maximize a window while one of the same app's windows is
-- opening becomes a request to keep it maximized. Every other request goes
-- through. Handlers for the same event can run in either order, so a window
-- counts as opening until this file's open handler has seen it, and for that
-- event after.
--
-- A dialog is part of the window that asked for it in the same way, even when
-- another process draws it, as the file picker a browser opens through the
-- desktop portal is. Omarchy leaves a window that floats on its own account --
-- a modal dialog, the portal's pickers, an app with a float rule of its own --
-- without its open tag, so any such window keeps a maximized one maximized,
-- and it opens above it, as a dialog does on Windows.
local OPENED_TAG = "omarchy-mode-opened"
local seen = {}
local opening = {}
for _, window in ipairs(hl.get_windows() or {}) do
  seen[window.address] = true
end

local function floats_on_its_own(window)
  return window.floating and not tagged(window, OPENED_TAG)
end

-- Whether the opening window belongs over a maximized one rather than beside
-- it: one of the same app's windows, or a dialog.
local function belongs_over(opened, window)
  return (opened.class ~= nil and opened.class ~= "" and opened.class == window.class)
    or floats_on_its_own(opened)
end

local function own_window_opening(window)
  -- Hyprland hands windows over as userdata; an address string is left be.
  local kind = type(window)
  if (kind ~= "table" and kind ~= "userdata") or not window.class or window.class == "" then
    return false
  end
  local id = window.workspace and window.workspace.id
  if not id then
    return false
  end
  for _, other in ipairs(hl.get_workspace_windows(tostring(id)) or {}) do
    if other.address ~= window.address and belongs_over(other, window)
      and (not seen[other.address] or opening[other.address]) then
      return true
    end
  end
  return false
end

-- Kept across config reloads, so a reload does not wrap the wrapper.
local window_dsp = hl.dsp.window
local fullscreen = window_dsp._windows_like_fullscreen or window_dsp.fullscreen
window_dsp._windows_like_fullscreen = fullscreen
window_dsp.fullscreen = function(args)
  if type(args) == "table" and args.mode == "maximized" and args.action == "unset" and own_window_opening(args.window) then
    return fullscreen({ mode = "maximized", action = "set", window = args.window })
  end
  return fullscreen(args)
end

hl.on("window.open", function(opened)
  if opened and opened.address then
    seen[opened.address] = true
    opening[opened.address] = true
    hl.timer(function()
      opening[opened.address] = nil
    end, { timeout = 1, type = "oneshot" })
  end

  local workspace_id = opened and opened.workspace and opened.workspace.id
  if not workspace_id or workspace_id < 1 then
    return
  end

  local again = {}
  for _, window in ipairs(hl.get_workspace_windows(tostring(workspace_id)) or {}) do
    if window.address ~= opened.address and maximized_boxes[window.address] and belongs_over(opened, window) then
      table.insert(again, window.address)
    end
  end
  if #again == 0 then
    return
  end
  -- A dialog goes above the maximized window even when that never left its
  -- maximized size, which leaves the dialog under it.
  local dialog = floats_on_its_own(opened)

  hl.timer(function()
    local restored = false
    for _, address in ipairs(again) do
      local window = hl.get_window("address:" .. address)
      if window and (window.fullscreen or 0) == 0 then
        hl.dispatch(hl.dsp.window.fullscreen({ mode = "maximized", action = "set", window = window }))
        restored = true
      end
    end

    -- Maximizing focuses the app's main window, which would close a menu the
    -- moment it opened, so the new window is given focus back and kept on top,
    -- with the pointer left where it is.
    local still = (restored or dialog) and hl.get_window("address:" .. opened.address)
    if still then
      local no_warps = hl.get_config("cursor.no_warps")
      hl.config({ cursor = { no_warps = true } })
      hl.dispatch(hl.dsp.focus({ window = still }))
      hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = still }))
      hl.timer(function()
        hl.config({ cursor = { no_warps = no_warps } })
      end, { timeout = 1, type = "oneshot" })
    end
  end, { timeout = 1, type = "oneshot" })
end)

-- Windows snapped before a reload are still watched after it.
keep_snapped()

hl.on("window.fullscreen", function(window)
  local workspace_id = window and window.workspace and window.workspace.id
  if not workspace_id or workspace_id < 1 then
    return
  end

  hl.timer(function()
    track_maximized(workspace_id)
  end, { timeout = 1, type = "oneshot" })
end)

-- Transparent and non-consuming, so the click still reaches the window.
local passthrough = { transparent = true, non_consuming = true, ignore_mods = true }

-- Hyprland keeps one bind per button, so others that need the left button
-- (web-nav.lua) add to these lists rather than binding it again. A press the
-- titlebar takes for its drag never comes here; one on a layer over it does.
M.on_press = {}
M.on_release = {}

local function pressed()
  button_held = true
  -- A press on a window still being watched hands it to the user.
  if next(settling) then
    local cursor = hl.get_cursor_pos()
    for address in pairs(settling) do
      local window = hl.get_window("address:" .. address)
      if not window or (cursor and pointer_on(window, cursor)) then
        settling[address] = nil
      end
    end
  end
  for _, hook in ipairs(M.on_press) do
    hook()
  end
  check_soon()
end

local function released()
  button_held = false
  for _, hook in ipairs(M.on_release) do
    hook()
  end
  check_soon()
end

hl.bind("mouse:272", pressed, passthrough)
hl.bind("mouse:272", released, {
  release = true,
  transparent = passthrough.transparent,
  non_consuming = passthrough.non_consuming,
  ignore_mods = passthrough.ignore_mods,
})

return M
