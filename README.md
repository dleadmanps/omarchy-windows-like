# Windows-like Windows for Omarchy

An [Omarchy](https://omarchy.org) shell plugin that makes floating workspaces
behave more like Windows:

- **Open-app indicators**: a short line under each open app in the dock, and a
  longer accent-coloured line under the app in focus.
- **Window previews**: hover an app in the dock to see a live preview of each
  of its open windows. Click a preview to bring that window to the front, or
  middle-click it to close it.
- **Click to minimize**: clicking the app in focus in the dock minimizes it.
  With several windows open, clicks cycle through them first.
- **Minimize in place**: minimizing from the dock makes the window disappear
  where it is, instead of sliding away.
- **Pointer stays put**: restoring or raising a window from the dock leaves the
  mouse pointer where it is, instead of moving it into the window.
- **Every window in the dock**: apps without a launcher entry still show up
  while they're open, and Omarchy's own terminal windows (such as the agent
  window) are grouped under the pinned terminal.
- **Titlebar stays in reach**: a floating window dropped with its titlebar under
  the top bar (or off the top of the screen) slides down so you can grab it
  again. New windows that open too tall shrink to fit.
- **Drag to snap**: drop a floating window with the pointer on the top bar to
  maximize it, or against the left or right screen edge to fill that half, or
  that quarter if the pointer is in the top or bottom tenth of the edge. The
  corners work from the top bar and the bottom edge too: within a tenth of
  either end, a drop there fills that quarter. A
  maximized window moves over to the other half to make room. A preview shows
  where the window will land while you drag.
- **Dialogs on top**: file pickers and other dialogs open above a maximized
  window and leave it maximized, instead of shrinking it and opening behind it.
- **Web app navigation**: web apps (sites opened as apps, such as GitHub) get
  back, forward and refresh buttons on their titlebar, and the page's address
  beside the title. Click the address to copy it, or type a new one to open it
  in a new window.

![Windows-like Windows](preview.png)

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

### Turn on floating mode

The dock and every feature only work on workspaces in floating mode, so switch
to it after installing:

- **One workspace**: press **Super + L** to cycle its layout (Tiling, Scrolling,
  Floating) until the notification says Floating. **Super + Alt + L** cycles
  back.
- **Every workspace**: open the Omarchy menu with **Super + Space** and pick
  **Appearance > Workspace Layout > Floating**.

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
| `drag-snap`      | Drop on the top bar to maximize, on a side edge to snap to a half or quarter |
| `window-previews` | Hovering a dock icon shows previews of that app's windows        |
| `web-nav`        | Back, forward, refresh and the address on web app titlebars       |
| `hover-focus`    | On floating workspaces, the window under the pointer becomes active without a click (off by default) |

Settings are kept in `~/.config/omarchy/windows-like.json`. The dock picks up
changes right away. `title-bar`, `drag-snap`, `web-nav` and `hover-focus` run inside Hyprland,
so changing them reloads Hyprland. The dock's own settings (position, auto-hide, pins) still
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
- `WebNav.qml` draws the address field on a web app's titlebar. `web-url` reads
  the page's address from the browser's session file, and `web-nav` runs the
  titlebar's back, forward and refresh buttons. Pressing a web app's titlebar
  reaches the address field's layer, so `hypr/windows-like/web-nav.lua` drags
  the window from there (and maximizes it on a double click).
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
- The web app address is the one the browser last saved, which can lag a few
  seconds behind the page. Typing a new address opens a new window, as the
  browser takes no address from outside for an app window.
- Any window that floats on its own (a dialog, or an app with its own float
  rule) opens over a maximized window instead of shrinking it.
- Hyprland allows only one maximized window per workspace. When you maximize a
  second one, the first keeps its full size behind it (and the dock stays hidden
  for it), then goes back to its own size once you move it.

## License

MIT. Includes code from Omarchy's dock, also MIT, © David Heinemeier Hansson.
