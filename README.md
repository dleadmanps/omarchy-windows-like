# Windows-like Windows for Omarchy

An [Omarchy](https://omarchy.org) shell plugin that makes floating workspaces
behave more like Windows:

- **Open-app indicators**: a short line under each open app in the dock, and a
  longer accent-coloured line under the app in focus.
- **Click to minimize**: clicking the app in focus in the dock minimizes it.
  With several windows open, clicks cycle through them first.
- **Pointer stays put**: restoring or raising a window from the dock leaves the
  mouse pointer where it is, instead of warping it into the window.
- **Titlebar stays in reach**: a floating window dropped with its titlebar under
  the top bar (or off the top of the screen) slides down so you can grab it
  again. New windows that open too tall shrink to fit.
- **Drag to snap**: drop a floating window with the pointer on the top bar to
  maximize it, or against the left or right screen edge to fill that half. A
  preview shows where it will land while you drag.

![Open-app indicators in the dock](preview.png)

These are the same changes proposed to Omarchy itself in
[#19401](https://github.com/omacom/omarchy/pull/19401),
[#19402](https://github.com/omacom/omarchy/pull/19402),
[#19403](https://github.com/omacom/omarchy/pull/19403),
[#19404](https://github.com/omacom/omarchy/pull/19404),
[#19405](https://github.com/omacom/omarchy/pull/19405) and
[#19513](https://github.com/omacom/omarchy/pull/19513), packaged so you can use
them now.

## Requirements

- Omarchy 4.5 or newer (the version with shell plugins and the dock).
- Floating workspaces. The dock and all of these behaviours only apply to
  workspaces in floating mode.
- `jq` and `python3`, both installed on Omarchy by default.

## Install

```bash
omarchy plugin add https://github.com/dleadmanps/omarchy-windows-like.git --enable
```

That's it. The plugin replaces Omarchy's dock with its own copy (the way
`omarchy plugin clone` does), and on first load turns on the window behaviour in
Hyprland. Hyprland reloads once while it does this. Everything starts switched
on.

### Optional: add a settings menu

```bash
~/.config/omarchy/plugins/dleadmanps.windows-like/windows-like menu add
```

This adds **Appearance > Windows-like** to the Omarchy menu (Super + Space),
with a row for each feature that shows a ✓ when it's on. It writes a
marked block to `~/.config/omarchy/extensions/omarchy-menu.jsonc` and doesn't
touch anything else there. `windows-like menu remove` takes it out again.

## Settings

Every feature can be switched on or off with the `windows-like` script that
comes with the plugin:

```bash
cd ~/.config/omarchy/plugins/dleadmanps.windows-like

./windows-like                       # show every setting
./windows-like click-minimize off    # on, off, or toggle
./windows-like drag-snap toggle
```

| Setting          | What it does                                                      |
|------------------|-------------------------------------------------------------------|
| `indicators`     | Lines under open apps in the dock                                 |
| `click-minimize` | Clicking the focused app's dock icon minimizes it                 |
| `keep-pointer`   | Raising a window from the dock leaves the pointer where it is     |
| `title-bar`      | Floating windows can't be dropped with their titlebar out of reach |
| `drag-snap`      | Drop on the top bar to maximize, on a side edge to snap to half   |

Settings are kept in `~/.config/omarchy/windows-like.json`. The dock picks up
changes right away. `title-bar` and `drag-snap` run inside Hyprland, so changing
them reloads Hyprland. The dock's own settings (position, auto-hide, pins) still
work as before through `omarchy dock`.

## Update

```bash
omarchy plugin update dleadmanps.windows-like
```

## Remove

```bash
~/.config/omarchy/plugins/dleadmanps.windows-like/windows-like uninstall
```

This removes the menu rows, the settings file and the Hyprland toggle, reloads
Hyprland, and runs `omarchy plugin remove`, which brings back Omarchy's own dock.

If you'd rather use the standard commands, `omarchy plugin disable
dleadmanps.windows-like` turns everything off and brings back Omarchy's dock
(the plugin reloads Hyprland itself as it unloads). `omarchy plugin remove
dleadmanps.windows-like` removes it the same way. The small toggle file it
leaves at `~/.local/state/omarchy/toggles/hypr/windows-like.lua` does nothing
once the plugin is gone, and you can delete it.

## How it works

- `Dock.qml`, `DockWindow.qml`, `DockModel.js` and `AppGrid.qml` are Omarchy
  4.5's dock with the changes above. The manifest marks the plugin as a clone of
  `omarchy.dock`, so enabling it switches off the built-in dock, and anything
  that talks to `omarchy.dock` (such as `omarchy dock`) reaches this one.
- `SnapPreview.qml` draws the box that shows where a dragged window will land.
- `hypr/windows-like/` is the Hyprland Lua that watches floating windows being
  dropped (`floating-bounds.lua`) and the tags it leaves for the dock
  (`floating-marks.lua`). The plugin loads it through a file in Omarchy's
  Hyprland toggles folder, `~/.local/state/omarchy/toggles/hypr/windows-like.lua`,
  which `windows-like` writes. That file only loads the Lua while the plugin is
  installed and enabled.

Like every Omarchy plugin, this runs as unsandboxed code in your shell and, for
the window behaviour, in Hyprland. Please read it before you install it.

## Demos

Click to minimize:

![Click to minimize](media/click-minimize.gif)

Titlebar kept in reach:

![Titlebar kept in reach](media/titlebar.gif)

Drag to maximize:

![Drag to maximize](media/drag-maximize.gif)

## Good to know

- The dock is a copy of Omarchy 4.5's. If a later Omarchy release changes its
  dock, you'll keep this version until the plugin is updated. If these changes
  are merged into Omarchy, remove the plugin and use the built-in settings.
- Hyprland allows only one maximized window per workspace. When you maximize a
  second one, the first keeps its full size behind it (and the dock stays hidden
  for it), then goes back to its own size once you move it.

## License

MIT. Includes code from Omarchy's dock, also MIT, © David Heinemeier Hansson.
