import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons

// The address field on the titlebar of the web app in focus. A web app is a
// browser window opened with --app, which has no toolbar of its own. The
// titlebar is Hyprland's (hyprbars), which takes no widgets, so this sits over
// it just right of the title; back, forward and refresh are titlebar buttons
// of its own (hypr/windows-like/web-nav.lua).
//
// The field shows the page's address, read from the browser's session log by
// the web-url script. The browser takes no address from outside for an app
// window, so one typed here opens as a new web app window.
Item {
  id: root

  property bool active: true

  // Web app windows carry the browser's app class: chrome-<site>-<profile>.
  readonly property var webAppClass: /^(chrome|chromium|brave|msedge|vivaldi|opera|helium)-.+__.*-[^-]+$/

  // While the address field is being typed in, the toolbar holds the keyboard,
  // and Hyprland then has no window in focus: the field stays with the web app
  // it was opened on.
  property var pinned: null
  readonly property var toplevel: root.editing && root.pinned ? root.pinned : Hyprland.activeToplevel
  readonly property var ipc: toplevel ? toplevel.lastIpcObject : null
  readonly property bool isWebApp: {
    if (!ipc || !ipc.class || !root.webAppClass.test(ipc.class)) return false
    var tags = ipc.tags || []
    var floatingWorkspace = tags.indexOf("omarchy-floating-workspace") !== -1
    var selfFramed = tags.indexOf("omarchy-self-framed") !== -1
    return floatingWorkspace && !selfFramed && ipc.floating === true && (ipc.fullscreen || 0) < 2
      && !!ipc.workspace && ipc.workspace.id >= 1
  }

  // Hyprland's titlebar, as omarchy's workspace-modes.lua sets it up.
  readonly property int barHeight: 30
  // What the titlebar shows, read from Hyprland once the shell starts. Omarchy
  // 4.5 has three buttons and the window's title; 4.6 adds a tile button and,
  // with titlebars new enough to have the option, the app's icon in place of
  // the title.
  property bool barTitle: true
  property bool barIcon: false
  // The titlebar's buttons, Omarchy's and the plugin's back, forward and
  // refresh (hypr/windows-like/web-nav.lua), and the bar's padding.
  readonly property int buttonsWidth: ((root.barIcon ? 4 : 3) + 3) * (20 + 8) + 10 + 6

  Process {
    running: true
    command: ["sh", "-c", "hyprctl -j getoption plugin:hyprbars:bar_title_enabled; hyprctl -j getoption plugin:hyprbars:bar_app_icon"]
    stdout: StdioCollector {
      onStreamFinished: {
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var option
          try { option = JSON.parse(lines[i]) } catch (e) { continue }
          if (!option || option.bool === undefined) continue
          if (option.option === "plugin:hyprbars:bar_title_enabled") root.barTitle = option.bool === true
          else if (option.option === "plugin:hyprbars:bar_app_icon") root.barIcon = option.bool === true
        }
      }
    }
  }

  // Hyprland says nothing while a window is dragged or resized, so its place is
  // read a few times a second while a web app is in focus. The field is drawn
  // apart from the titlebar and would trail behind a drag, so it steps aside
  // while the window moves and comes back once it stands still. Hyprland gives
  // the place a move ends at as it starts, and the window then glides there
  // (the snap on a drop, the titlebar brought back into reach), so standing
  // still is waited out for longer than the glide takes.
  property var placed: null
  property bool settled: false
  readonly property int settleDelay: 400
  property double lastChange: 0
  // The left button held on the titlebar: the field stays away until it is
  // let go, moving or not. Hyprland reports no mouse buttons, so the toolbar's
  // surface spans the titlebar up to its buttons, unseen but for the field,
  // and sees the press and the release itself; the window is dragged from
  // hypr/windows-like/web-nav.lua. A window dropped after a drag may still be
  // snapped into place, so the field waits out the glide there too. Let go of
  // by itself after a minute, should the release never be seen.
  property bool held: false
  property var heldFrom: null
  function holdStart() {
    root.heldFrom = root.placed
    root.held = true
  }
  function letGo() {
    var from = root.heldFrom
    var box = root.placed
    if (from && box && (from.x !== box.x || from.y !== box.y || from.width !== box.width || from.height !== box.height)) {
      root.lastChange = Date.now()
      root.settled = false
    }
    root.heldFrom = null
    root.held = false
  }
  onHeldChanged: if (held) heldTimeout.restart()
  Timer {
    id: heldTimeout
    interval: 60000
    onTriggered: root.letGo()
  }

  function monitorFor(name) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      if (monitors[i].name === name) return monitors[i]
    }
    return null
  }

  function screenNamed(name) {
    for (var i = 0; i < Quickshell.screens.length; i++) {
      if (Quickshell.screens[i].name === name) return Quickshell.screens[i]
    }
    return null
  }

  function update() {
    if (!root.active || !root.isWebApp || !ipc.at || !ipc.size) {
      root.placed = null
      root.settled = false
      return
    }
    var monitor = root.monitorFor(root.monitorName(ipc.monitor))
    var monitorIpc = monitor ? monitor.lastIpcObject : null
    if (!monitorIpc) return
    var box = {
      address: String(ipc.address),
      monitor: monitor.name,
      x: ipc.at[0] - monitorIpc.x,
      y: ipc.at[1] - monitorIpc.y,
      width: ipc.size[0],
      height: ipc.size[1]
    }
    var was = root.placed
    var same = !!was && was.address === box.address && was.monitor === box.monitor && was.x === box.x
      && was.y === box.y && was.width === box.width && was.height === box.height
    // A window newly in focus shows the field at once; one that moved waits
    // until it has stood still for longer than a glide takes.
    var now = Date.now()
    var newWindow = !was || was.address !== box.address
    if (newWindow) root.lastChange = 0
    else if (!same) root.lastChange = now
    root.settled = newWindow || now - root.lastChange >= root.settleDelay
    root.placed = box
  }

  function monitorName(id) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      if (monitors[i].id === id) return monitors[i].name
    }
    return ""
  }

  Timer {
    id: tracker
    interval: 80
    repeat: true
    running: root.active && root.isWebApp
    // Read on every tick, not only when Hyprland's answer changes: a window
    // that has stopped moving gives the same answer, which is what settles it.
    onTriggered: {
      Hyprland.refreshToplevels()
      root.update()
    }
  }

  onIsWebAppChanged: update()
  onIpcChanged: update()
  onActiveChanged: update()

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "activewindowv2" || name === "fullscreen" || name === "changefloatingmode" || name === "movewindowv2") {
        Hyprland.refreshToplevels()
      }
    }
  }

  // The titlebar takes the theme's raised surface, as workspace-modes.lua
  // picks it, so the toolbar covers the title running under it unseen.
  property var theme: ({})
  FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var colors = {}
      var lines = text().split("\n")
      for (var i = 0; i < lines.length; i++) {
        var match = lines[i].match(/^\s*([\w_]+)\s*=\s*"(#[0-9a-fA-F]{6})"/)
        if (match) colors[match[1]] = match[2]
      }
      root.theme = colors
    }
  }
  readonly property color barColor: {
    var background = root.theme.background || "#1a1b26"
    var titlebar = root.theme.lighter_background
    if (!titlebar || titlebar === background) titlebar = root.theme.selection || background
    return titlebar
  }
  readonly property color textColor: root.theme.foreground || "#c0caf5"

  // An address opens as it is, a bare site name over https, and anything else
  // as a search.
  function addressFor(text) {
    var value = String(text || "").trim()
    if (!value) return ""
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(value)) return value
    if (!/\s/.test(value) && (/^[^\/]+\.[a-z]{2,}(?::\d+)?(\/.*)?$/i.test(value) || /^localhost(:\d+)?(\/.*)?$/i.test(value))) {
      return (/^localhost/i.test(value) ? "http://" : "https://") + value
    }
    return "https://www.google.com/search?q=" + encodeURIComponent(value)
  }

  function open(text) {
    var address = root.addressFor(text)
    if (address) Util.execDetached("omarchy-launch-webapp " + Util.shellQuote(address))
  }

  // The page the web app is on, read from the browser's session log by the
  // web-url script next to this file. The browser writes the log a few seconds
  // after a page changes, so it is read on each change of window or title, and
  // again a moment later.
  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "")).replace(/\/$/, "")
  readonly property string pageKey: root.isWebApp && root.ipc ? String(root.ipc.address) + "\n" + String(root.ipc.title || "") : ""
  property string currentUrl: ""
  property string urlAddress: ""
  property bool urlPending: false

  onPageKeyChanged: {
    var address = root.ipc ? String(root.ipc.address) : ""
    if (address !== root.urlAddress) root.currentUrl = ""
    root.urlAddress = address
    root.readUrl()
    urlRetry.restart()
  }

  function readUrl() {
    if (!root.pageKey || !root.ipc) return
    if (urlProc.running) {
      root.urlPending = true
      return
    }
    urlProc.forKey = root.pageKey
    urlProc.command = [root.pluginDir + "/web-url", String(root.ipc.class), String(root.ipc.title || "")]
    urlProc.running = true
  }

  Process {
    id: urlProc
    property string forKey: ""
    stdout: StdioCollector {
      onStreamFinished: {
        var url = text.trim()
        if (url && urlProc.forKey === root.pageKey) root.currentUrl = url
      }
    }
    onExited: if (root.urlPending) {
      root.urlPending = false
      Qt.callLater(root.readUrl)
    }
  }

  Timer {
    id: urlRetry
    interval: 3000
    onTriggered: root.readUrl()
  }

  // Back to the web app once the field is done with, without moving the
  // pointer into it.
  function refocus(address) {
    if (!address) return
    var target = "window = \"address:" + address + "\""
    var lua = "local saved = hl.get_config(\"cursor.no_warps\"); hl.config({ cursor = { no_warps = true } }); "
      + "hl.dispatch(hl.dsp.focus({ " + target + " })); "
      + "hl.timer(function() hl.config({ cursor = { no_warps = saved } }) end, { timeout = 1, type = \"oneshot\" })"
    Util.execDetached("hyprctl eval " + Util.shellQuote(lua))
  }

  // Clicking anywhere else, the web app's own page included, focuses a window,
  // which ends the typing. Hyprland's focus grab cannot do it: the press that
  // opens the field also starts the titlebar's window drag, which the grab
  // takes for a click outside.
  property double editingSince: 0
  Connections {
    target: Hyprland
    enabled: root.editing
    function onRawEvent(event) {
      if (String(event ? event.name : "") === "activewindowv2" && Date.now() - root.editingSince > 400) root.editing = false
    }
  }

  function startEditing() {
    root.editingSince = Date.now()
    root.pinned = Hyprland.activeToplevel
    input.text = root.currentUrl
    root.editing = true
    root.readUrl()
  }

  function finishEditing(text) {
    var typed = String(text || "").trim()
    if (typed && typed !== root.currentUrl) root.open(typed)
    root.editing = false
  }

  readonly property bool shown: !!root.placed && ((root.settled && !root.held) || root.editing) && root.placed.width >= 420

  // The title as hyprbars draws it: monospace at 12, left-aligned past the
  // bar's padding, after the app's icon (the bar's height less 12, so 18) when
  // it shows one. The toolbar starts just right of them.
  readonly property int titlePadding: 10
  readonly property int titleGap: 16
  readonly property int iconWidth: root.barIcon ? (root.barTitle ? 18 + 6 : 18) : 0
  TextMetrics {
    id: titleMetrics
    font.family: "monospace"
    font.pixelSize: 12
    text: root.ipc && root.ipc.title ? root.ipc.title : ""
  }
  // Right of the title while there is room, and otherwise against the window
  // buttons, over the end of a long title.
  readonly property int minGroupWidth: 200
  readonly property int maxGroupWidth: 420
  readonly property var group: {
    if (!root.placed) return { x: 0, width: 0 }
    var right = root.placed.x + root.placed.width - root.buttonsWidth
    var title = root.barTitle ? Math.ceil(titleMetrics.advanceWidth) : 0
    var left = root.placed.x + root.titlePadding + root.iconWidth + title + root.titleGap
    var room = right - left
    if (room >= root.minGroupWidth) return { x: left, width: Math.min(root.maxGroupWidth, room) }
    var width = Math.min(root.maxGroupWidth, Math.max(root.minGroupWidth, Math.round(root.placed.width * 0.4)))
    return { x: right - width, width: width }
  }
  property bool editing: false
  onShownChanged: if (!shown) editing = false
  readonly property var targetScreen: root.placed ? root.screenNamed(root.placed.monitor) : null

  PanelWindow {
    id: bar

    readonly property int inset: 3
    // From the window's left edge to the titlebar's buttons.
    readonly property int stripWidth: root.placed ? Math.max(1, root.placed.width - root.buttonsWidth) : 1

    screen: root.targetScreen
    // Kept on screen, unseen, while the button is held, to see it let go.
    visible: !!root.targetScreen && !!root.placed && root.placed.width >= 420 && (root.shown || root.held)
    color: "transparent"
    WlrLayershell.namespace: "omarchy-web-nav"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: root.editing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    // Placed in the screen's own coordinates, over the bar's reserved edge too.
    exclusionMode: ExclusionMode.Ignore
    exclusiveZone: 0

    anchors { top: true; left: true }
    margins {
      left: root.placed ? root.placed.x : 0
      top: root.placed ? root.placed.y - root.barHeight + inset : 0
    }
    implicitWidth: stripWidth
    implicitHeight: root.barHeight - inset * 2

    // The rest of the titlebar: a press here drags the window or, twice,
    // maximizes it (web-nav.lua), and only hides the field here.
    MouseArea {
      id: grip
      anchors.fill: parent
      hoverEnabled: true
      onPressed: root.holdStart()
      onReleased: root.letGo()
      onCanceled: root.letGo()
    }

    Rectangle {
      x: root.group.x - (root.placed ? root.placed.x : 0)
      width: Math.max(1, root.group.width)
      height: parent.height
      color: root.barColor
      visible: root.shown

      Rectangle {
        id: field
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: parent.height
        radius: Style.cornerRadius
        color: Qt.alpha(root.textColor, root.editing ? 0.12 : (fieldMouse.containsMouse ? 0.09 : 0.06))
        border.width: root.editing ? 1 : 0
        border.color: Commons.Color.accent

        TextInput {
          id: input
          anchors.fill: parent
          anchors.leftMargin: 8
          anchors.rightMargin: 8
          verticalAlignment: TextInput.AlignVCenter
          clip: true
          color: root.textColor
          selectionColor: Commons.Color.accent
          selectByMouse: true
          font.family: "monospace"
          font.pixelSize: 12
          enabled: root.editing
          visible: root.editing

          onAccepted: root.finishEditing(text)
          Keys.onEscapePressed: root.editing = false
        }

        // The page's address while the field is not being typed in, or a
        // hint until it is known.
        Text {
          anchors.fill: input
          visible: !root.editing
          verticalAlignment: Text.AlignVCenter
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: root.currentUrl || "Type an address to open in a new window"
          color: root.currentUrl ? Qt.alpha(root.textColor, 0.85) : Qt.alpha(root.textColor, 0.5)
          font: input.font
        }

        MouseArea {
          id: fieldMouse
          anchors.fill: parent
          visible: !root.editing
          hoverEnabled: true
          cursorShape: Qt.IBeamCursor
          // On press: the titlebar under the field starts a window drag on
          // the same press, which takes the release, so a click never comes.
          onPressed: root.startEditing()
        }
      }
    }
  }

  // Typing in the field starts with the page's address selected, so it can be
  // copied or typed over.
  onEditingChanged: {
    if (editing) {
      Qt.callLater(function() {
        input.forceActiveFocus()
        input.selectAll()
      })
      return
    }
    var address = root.pinned && root.pinned.lastIpcObject ? String(root.pinned.lastIpcObject.address || "") : ""
    root.pinned = null
    input.text = ""
    root.refocus(address)
  }
}
