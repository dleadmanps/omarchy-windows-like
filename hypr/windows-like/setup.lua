-- Loaded on every Hyprland config load by the toggle the windows-like script
-- writes to ~/.local/state/omarchy/toggles/hypr/windows-like.lua, with the
-- settings from ~/.config/omarchy/windows-like.json.

return function(settings)
  -- Newer Omarchy names the apps that draw their own titlebar (and get no
  -- hyprbars titlebar). Tagging them tells floating-bounds.lua there is no
  -- titlebar above such a window. Omarchy 4.5 gives every window a titlebar.
  -- From 4.6 (which names o.chromium_browsers) those apps are the Chromium
  -- browsers, and they get a titlebar after all when set to use the system
  -- title bar, as Omarchy sets them, so none is tagged.
  if o and o.self_framed_apps and not o.chromium_browsers then
    hl.window_rule({ match = { class = o.self_framed_apps }, tag = "+omarchy-self-framed" })
  end

  -- The snap preview opens and closes as the drag goes, without a fade.
  hl.layer_rule({ match = { namespace = "^omarchy-window-snap$" }, no_anim = true, animation = "none" })

  local bounds = require("windows-like.floating-bounds")
  bounds.keep_title_bar = settings.title_bar == true
  bounds.drop_maximize = settings.drag_snap == true
  -- Where the plugin's helper scripts are (x11-min-size).
  bounds.plugin_dir = settings.plugin_dir

  -- Back, forward and refresh on the titlebar, for web apps and browsers.
  if settings.web_nav and settings.plugin_dir then
    require("windows-like.web-nav").setup(settings.plugin_dir, bounds)
  end

  -- The window under the pointer becomes active on floating workspaces too.
  if settings.hover_focus then
    require("windows-like.hover-focus").setup()
  end

  -- Marks for the dock are only taken off by floating-bounds as a window is
  -- moved, so with drag-snap off they are cleared on every load.
  if not bounds.drop_maximize then
    require("windows-like.floating-marks").clear()
  end
end
