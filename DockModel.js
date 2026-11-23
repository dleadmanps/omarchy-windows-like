// The dock's state that does not need Quickshell: where it sits, which apps it
// shows, and which window a click brings forward.

var POSITIONS = ["top", "bottom", "left", "right"]

function normalizePosition(value) {
  var position = String(value || "").trim().toLowerCase()
  return POSITIONS.indexOf(position) >= 0 ? position : "bottom"
}

function isVertical(position) {
  var normalized = normalizePosition(position)
  return normalized === "left" || normalized === "right"
}

function normalizeId(value) {
  var id = String(value || "").trim()
  if (id.slice(-8) === ".desktop") id = id.slice(0, -8)
  return id
}

function pinnedIds(dockConfig, defaultsConfig) {
  var source = dockConfig && Array.isArray(dockConfig.pinned) ? dockConfig.pinned
    : (defaultsConfig && Array.isArray(defaultsConfig.pinned) ? defaultsConfig.pinned : [])
  var ids = []
  for (var i = 0; i < source.length; i++) {
    var id = normalizeId(source[i])
    if (id && ids.indexOf(id) === -1) ids.push(id)
  }
  return ids
}

// Every window on a regular workspace belongs in the dock, as on the Windows
// taskbar, desktop entry or not: the agent window and the other terminal apps
// Omarchy opens have none. Anything parked on a special workspace, such as the
// scratchpad, stays out of it, except a minimized window, since the dock is the
// only way back to it.
function isDockWindow(window) {
  if (!window || !window.key) return false
  if (window.minimized === true) return true
  return window.workspaceId >= 1
}

// Minimizing moves a window to this special workspace, and the dock brings it
// back.
var MINIMIZED_WORKSPACE = "special:minimized"

function isMinimizedWorkspace(name) {
  return String(name || "") === MINIMIZED_WORKSPACE
}

// A terminal app's window carries the app id its launcher gave the terminal,
// which no desktop entry names as its class. The entry that passes that app id
// claims it, and so does a terminal entry for the command Omarchy's TUI
// launcher named it after (org.omarchy.nvim for nvim). Entries are
// { id, execString, command, runInTerminal }.
function claimingEntryId(appId, entries) {
  var id = String(appId || "")
  if (!id) return ""
  var list = entries || []
  var flag = "--app-id=" + id
  for (var i = 0; i < list.length; i++) {
    var words = String(list[i].execString || "").split(/\s+/)
    if (words.indexOf(flag) >= 0) return list[i].id
  }
  if (id.indexOf("org.omarchy.") !== 0) return ""
  var command = id.slice("org.omarchy.".length)
  for (var j = 0; j < list.length; j++) {
    var program = String((list[j].command || [])[0] || "")
    if (list[j].runInTerminal && program.slice(program.lastIndexOf("/") + 1) === command) return list[j].id
  }
  return ""
}

// The terminal app Omarchy's own terminal windows belong to: of the installed
// terminal emulators, the first one pinned, else the first.
function terminalEntryId(terminalIds, pinned) {
  var ids = terminalIds || []
  for (var i = 0; i < (pinned || []).length; i++) {
    if (ids.indexOf(pinned[i]) >= 0) return pinned[i]
  }
  return ids.length > 0 ? ids[0] : ""
}

// Omarchy opens its terminal apps, such as the agent window, in the terminal
// with an org.omarchy. app id. One that no entry claims is still a terminal
// window, so it joins the terminal's icon rather than getting one of its own.
function omarchyTerminalId(appId, terminalId) {
  return String(appId || "").indexOf("org.omarchy.") === 0 ? (terminalId || "") : ""
}

// Pinned apps come first, in pin order, whether or not they run. Running apps
// that are not pinned follow in the order their first window appeared. Each
// window is { key, workspaceId, ... } where key is the desktop id of the entry
// that claims it, or its app id if none does.
function buildItems(pinned, windows) {
  var items = []
  var byKey = {}

  function itemFor(key, isPinned) {
    if (!byKey[key]) {
      byKey[key] = { key: key, pinned: isPinned, windows: [] }
      items.push(byKey[key])
    }
    return byKey[key]
  }

  for (var i = 0; i < (pinned || []).length; i++) {
    if (pinned[i]) itemFor(pinned[i], true)
  }

  for (var j = 0; j < (windows || []).length; j++) {
    var window = windows[j]
    if (isDockWindow(window)) itemFor(window.key, false).windows.push(window)
  }

  return items
}

// Puts the items in the dock's own order, which the dock keeps for the
// session: an app keeps its slot while it stays in the dock, and an app that
// joins goes at the end. Items the order does not know yet follow in the order
// buildItems gave them.
function orderItems(items, order) {
  var byKey = {}
  for (var i = 0; i < (items || []).length; i++) byKey[items[i].key] = items[i]
  var result = []
  var placed = {}
  for (var j = 0; j < (order || []).length; j++) {
    var key = order[j]
    if (byKey[key] && !placed[key]) {
      result.push(byKey[key])
      placed[key] = true
    }
  }
  for (var k = 0; k < (items || []).length; k++) {
    if (!placed[items[k].key]) result.push(items[k])
  }
  return result
}

// The order with key moved to index, counted once key has left its old slot.
function orderWithKeyAt(order, key, index) {
  var keys = (order || []).filter(function(other) { return other !== key })
  keys.splice(Math.max(0, Math.min(keys.length, index)), 0, key)
  return keys
}

// Where a dragged icon lands: its own slot moved by however many slots the
// pointer has travelled, kept within the dock.
function dropIndex(fromIndex, offset, slotSize, count) {
  if (count <= 0 || !(slotSize > 0)) return fromIndex
  var target = fromIndex + Math.round(offset / slotSize)
  return Math.max(0, Math.min(count - 1, target))
}

// The pins to save for the dock's order: the pinned apps in that order, then
// pins the dock is not showing, because their app is not installed, as they
// were. pinned holds the pinned desktop ids as keys.
function pinsInOrder(order, pinned, allPinned) {
  var result = (order || []).filter(function(key) { return pinned[key] === true })
  for (var i = 0; i < (allPinned || []).length; i++) {
    if (result.indexOf(allPinned[i]) === -1 && (order || []).indexOf(allPinned[i]) === -1) result.push(allPinned[i])
  }
  return result
}

// The window a click on an app brings forward. Windows on the workspace in
// front of the user come first, then minimized ones, which come back to it,
// and only then those on other workspaces. Clicking again while one of them
// is focused moves on to the next in that order. Windows are
// { workspaceId, minimized, activated }.
function pickWindow(windows, workspaceId) {
  var list = windows || []
  if (list.length === 0) return -1

  function rank(window) {
    if (window.minimized) return 1
    return window.workspaceId === workspaceId ? 0 : 2
  }

  var order = list.map(function(window, index) { return index })
  order.sort(function(a, b) { return rank(list[a]) - rank(list[b]) || a - b })

  for (var i = 0; i < order.length; i++) {
    if (list[order[i]].activated) return order[(i + 1) % order.length]
  }
  return order[0]
}


// What a click on an app does. With minimizes set, as on the Windows taskbar,
// the app in focus is put away once the click has been through its windows.
// Clicks cycle through the app's windows as pickWindow orders them, and the one
// on the last window showing on its workspace minimizes it; a single window
// minimizes at once. Answers { action, index }, where action is "minimize",
// "focus" or "launch".
function clickAction(windows, workspaceId, minimizes) {
  var list = windows || []
  if (list.length === 0) return { action: "launch", index: -1 }
  var focused = -1
  for (var i = 0; i < list.length; i++) {
    if (list[i].activated && !list[i].minimized) focused = i
  }

  // Only a window on the dock's own workspace is put away: the dock takes no
  // keyboard focus, so the app can be in focus on another screen's workspace.
  if (minimizes && focused >= 0 && list[focused].workspaceId === workspaceId) {
    var last = -1
    for (var j = 0; j < list.length; j++) {
      if (!list[j].minimized && list[j].workspaceId === workspaceId) last = j
    }
    if (last === focused) return { action: "minimize", index: focused }
  }

  var index = pickWindow(list, workspaceId)
  return index < 0 ? { action: "launch", index: -1 } : { action: "focus", index: index }
}

// The Lua that runs a bring-forward's dispatches with Hyprland's pointer warp
// off, so a window the dock raises in front of the pointer leaves it where it
// is. The user's own setting is saved once and put back on the next tick, so
// two clicks landing before that tick still restore it rather than the "off"
// the first one left.
function keepPointerLua(steps) {
  return [
    "if o.dock_saved_no_warps == nil then o.dock_saved_no_warps = hl.get_config(\"cursor.no_warps\") end",
    "hl.config({ cursor = { no_warps = true } })"
  ].concat((steps || []).map(function(step) { return "hl.dispatch(" + step + ")" })).concat([
    "hl.timer(function() if o.dock_saved_no_warps ~= nil then hl.config({ cursor = { no_warps = o.dock_saved_no_warps } }); o.dock_saved_no_warps = nil end end, { timeout = 1, type = \"oneshot\" })"
  ]).join("; ")
}

if (typeof module !== "undefined") {
  module.exports = {
    normalizePosition: normalizePosition,
    isVertical: isVertical,
    normalizeId: normalizeId,
    pinnedIds: pinnedIds,
    isDockWindow: isDockWindow,
    isMinimizedWorkspace: isMinimizedWorkspace,
    claimingEntryId: claimingEntryId,
    terminalEntryId: terminalEntryId,
    omarchyTerminalId: omarchyTerminalId,
    buildItems: buildItems,
    orderItems: orderItems,
    orderWithKeyAt: orderWithKeyAt,
    dropIndex: dropIndex,
    pinsInOrder: pinsInOrder,
    pickWindow: pickWindow,
    clickAction: clickAction,
    keepPointerLua: keepPointerLua
  }
}
