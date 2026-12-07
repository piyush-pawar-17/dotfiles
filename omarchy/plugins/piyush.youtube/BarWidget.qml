import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// YouTube and YouTube Music in the bar: the site's glyph, a small visualizer,
// and the playing title scrolling; a card per player with transport controls
// and a seek bar, tinted from its artwork; and a "now playing" toast when the
// track changes.
BarWidget {
  id: root
  moduleName: "piyush.youtube"

  readonly property string youtubeGlyph: "\u{F05C3}"   // md-youtube
  readonly property string musicGlyph: "\u{F0386}"     // md-music_circle
  readonly property string playGlyph: "\u{F040A}"      // md-play
  readonly property string pauseGlyph: "\u{F03E4}"     // md-pause
  readonly property string previousGlyph: "\u{F04AE}"  // md-skip_previous
  readonly property string nextGlyph: "\u{F04AD}"      // md-skip_next

  readonly property color fg: bar ? bar.foreground : Commons.Color.foreground
  readonly property color barFg: bar ? bar.barForeground : Commons.Color.foreground
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  property real maxLabelWidth: Style.space(180)

  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property var windows: ToplevelManager.toplevels ? ToplevelManager.toplevels.values : []

  // [{ player, kind }], playing first. Rebuilt only when a player, its track,
  // or a window title changes, never on a clock.
  property var entries: []
  property var rememberedKinds: ({})
  property var lastTitles: ({})
  property string entriesSignature: ""

  readonly property var primary: entries.length > 0 ? entries[0].player : null
  readonly property string primaryKind: entries.length > 0 ? entries[0].kind : ""
  readonly property bool primaryPlaying: !!primary && !!primary.isPlaying
  readonly property bool anyPlaying: {
    for (var i = 0; i < entries.length; i++) if (entries[i].player && entries[i].player.isPlaying) return true
    return false
  }
  readonly property string barTitle: primary ? Model.cleanText(primary.trackTitle) : ""
  readonly property string barGlyphs: {
    var hasMusic = false, hasVideo = false
    for (var i = 0; i < entries.length; i++) {
      if (entries[i].kind === "music") hasMusic = true
      else hasVideo = true
    }
    // The primary player's site first, the other after it.
    var parts = []
    if (primaryKind === "youtube") {
      parts.push(youtubeGlyph)
      if (hasMusic) parts.push(musicGlyph)
    } else {
      if (hasMusic) parts.push(musicGlyph)
      if (hasVideo) parts.push(youtubeGlyph)
    }
    return parts.join(" ")
  }

  property bool popupOpen: false
  // The bar's summon/hide/toggle routing looks for open/close/opened, so
  // `omarchy-shell shell toggle piyush.youtube` can be bound to a key.
  readonly property bool opened: popupOpen
  function open() { if (entries.length > 0) { toastOpen = false; popupOpen = true } }
  function close() { popupOpen = false }

  // ------------------------------------------------------------------ toast
  property bool toastOpen: false
  property var toastPlayer: null
  property string toastKind: ""

  readonly property string screenName: {
    var w = root.QsWindow.window
    return w && w.screen ? String(w.screen.name || "") : ""
  }
  readonly property bool onFocusedMonitor: !screenName || !Hyprland.focusedMonitor || Hyprland.focusedMonitor.name === screenName

  // A popout identity of its own, so the bar can close the toast when another
  // popout opens.
  QtObject {
    id: toastKey
    function close() { root.toastOpen = false }
  }

  function announce(player, kind) {
    if (popupOpen || !onFocusedMonitor || !bar) return
    // Never push aside a popout the user opened.
    if (bar.activePopout && bar.activePopout !== toastKey) return
    toastPlayer = player
    toastKind = kind
    toastOpen = true
    toastTimer.restart()
  }

  // --------------------------------------------------------------- helpers
  function glyphFor(kind) { return kind === "music" ? musicGlyph : youtubeGlyph }

  function kindLabel(kind) {
    return kind === "music" ? strings.t("kind.music") : strings.t("kind.youtube")
  }

  function trackLine(player) {
    if (!player) return ""
    var title = Model.cleanText(player.trackTitle) || strings.t("untitled")
    var artist = Model.cleanText(player.trackArtist)
    return artist ? title + " — " + artist : title
  }

  function windowList() {
    var wins = []
    for (var w = 0; w < windows.length; w++) {
      var win = windows[w]
      wins.push(win ? { title: win.title || "", appId: win.appId || "" } : null)
    }
    return wins
  }

  function rebuild() {
    var wins = windowList()
    var nextKinds = {}
    var nextTitles = {}
    var list = []
    var change = null

    for (var i = 0; i < players.length; i++) {
      var p = players[i]
      var key = Model.playerKey(p)
      if (!key) continue
      var kind = Model.classify(p, wins, rememberedKinds[key])
      if (!kind) continue
      nextKinds[key] = kind

      // A stopped tab with no track (navigated away) has nothing to control.
      // A playing one may only be mid-skip, so it stays.
      var title = Model.cleanText(p.trackTitle)
      if (!title && !p.isPlaying) continue
      list.push({ player: p, kind: kind })

      if (Model.isTrackChange(lastTitles[key], title, p.isPlaying) && !change) change = { player: p, kind: kind }
      nextTitles[key] = title || lastTitles[key] || ""
    }
    list.sort(Model.compareEntries)

    rememberedKinds = nextKinds
    lastTitles = nextTitles
    var signature = list.map(function(e) { return Model.playerKey(e.player) + "=" + e.kind }).join("|")
    if (signature !== entriesSignature) {
      entriesSignature = signature
      entries = list
    }
    if (list.length === 0) { popupOpen = false; toastOpen = false }
    if (change) announce(change.player, change.kind)
  }

  function scheduleRebuild() { rebuildTimer.restart() }

  function togglePlaying(player) {
    if (!player) return
    if (player.canTogglePlaying) player.togglePlaying()
    else if (player.isPlaying && player.canPause) player.pause()
    else if (!player.isPlaying && player.canPlay) player.play()
  }

  // Chrome does not take MPRIS Raise, so focus the window showing the player.
  // A background tab can only be reached through its window.
  function jumpTo(player, kind) {
    var index = Model.windowIndexFor(player, kind, windowList())
    if (index < 0) return
    var win = windows[index]
    if (win && win.activate) win.activate()
    popupOpen = false
    toastOpen = false
  }

  // ------------------------------------------------------------ visualizer
  // cava listens to the default output and writes levels on stdout; it runs
  // only while a YouTube player plays and this bar is actually on screen.
  property bool cavaAvailable: false
  property var levels: []
  readonly property bool visualizerWanted: anyPlaying && root.visible && !!bar && !bar.barHidden
    && !bar.sessionLocked && !root.underFullscreen && !Style.reduceMotion
  readonly property string cavaConfig: decodeURIComponent(String(Qt.resolvedUrl("cava.conf")).replace(/^file:\/\//, ""))

  onAnyPlayingChanged: if (anyPlaying && !cavaAvailable && !cavaCheck.running) cavaCheck.running = true

  Process {
    id: cavaCheck
    command: ["sh", "-c", "command -v cava"]
    running: false
    onExited: function(code) { root.cavaAvailable = code === 0 }
  }

  Process {
    id: cava
    command: ["cava", "-p", root.cavaConfig]
    running: root.cavaAvailable && root.visualizerWanted
    onRunningChanged: if (!running) root.levels = []
    stdout: SplitParser {
      onRead: function(line) { root.levels = Model.parseLevels(line, 5, 100) }
    }
  }

  // ----------------------------------------------------------------- wiring
  visible: entries.length > 0
  implicitWidth: visible ? row.implicitWidth + Style.space(14) : 0
  implicitHeight: barSize

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Component.onCompleted: {
    rebuild()
    cavaCheck.running = true
  }
  onPlayersChanged: scheduleRebuild()
  onWindowsChanged: scheduleRebuild()

  Timer {
    id: rebuildTimer
    interval: 150
    repeat: false
    onTriggered: root.rebuild()
  }

  Instantiator {
    model: root.players
    delegate: Connections {
      required property var modelData
      target: modelData
      function onTrackTitleChanged() { root.scheduleRebuild() }
      function onTrackArtUrlChanged() { root.scheduleRebuild() }
      function onMetadataChanged() { root.scheduleRebuild() }
      function onIsPlayingChanged() { root.scheduleRebuild() }
    }
  }

  Instantiator {
    model: root.windows
    delegate: Connections {
      required property var modelData
      target: modelData
      function onTitleChanged() { root.scheduleRebuild() }
    }
  }

  // MPRIS reports position only on request: ask once a second, and only while
  // the card is open and something in it is moving.
  Timer {
    interval: 1000
    repeat: true
    running: root.popupOpen && root.anyPlaying
    onTriggered: {
      for (var i = 0; i < root.entries.length; i++) {
        var p = root.entries[i].player
        if (p && p.isPlaying && p.positionSupported) p.positionChanged()
      }
    }
  }

  Timer {
    id: toastTimer
    interval: 4500
    repeat: false
    onTriggered: {
      if (toast.containsMouse) restart()
      else root.toastOpen = false
    }
  }

  // -------------------------------------------------------------- bar item
  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(6)
    Text {
      id: glyph
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      text: root.barGlyphs
      color: root.barFg
      opacity: root.anyPlaying ? 1 : 0.6
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
    }

    // Visualizer: five thin bars, drawn only while cava feeds them.
    Item {
      id: viz
      visible: !root.vertical && root.levels.length > 0
      width: visible ? bars.implicitWidth : 0
      height: Style.font.body
      anchors.verticalCenter: parent.verticalCenter

      Row {
        id: bars
        anchors.bottom: parent.bottom
        spacing: Math.max(1, Style.space(1.5))
        Repeater {
          model: 5
          Rectangle {
            required property int index
            readonly property real level: index < root.levels.length ? root.levels[index] : 0
            width: Math.max(2, Style.space(2.5))
            height: Math.max(2, Math.round(viz.height * level))
            radius: width / 2
            anchors.bottom: parent.bottom
            color: root.barFg
            opacity: 0.85
          }
        }
      }
    }

    Item {
      id: scrollClip
      width: Math.min(root.maxLabelWidth, labelText.implicitWidth)
      height: glyph.height
      clip: true
      anchors.verticalCenter: parent.verticalCenter
      visible: !root.vertical && root.barTitle !== ""

      Text {
        id: labelText
        textFormat: Text.PlainText
        text: root.barTitle
        color: root.barFg
        opacity: root.primaryPlaying ? 1 : 0.6
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        anchors.verticalCenter: parent.verticalCenter

        property bool needsScroll: implicitWidth > scrollClip.width

        // Each frame redraws the bar, so it scrolls only while playing and on
        // screen, and reads from its start again when it stops.
        NumberAnimation on x {
          id: scrollAnim
          running: labelText.needsScroll && root.primaryPlaying && root.visible && !!root.bar && !root.bar.barHidden
            && !root.underFullscreen && !root.bar.sessionLocked && !root.popupOpen && !root.vertical && !Style.reduceMotion
          onRunningChanged: if (!running) labelText.x = 0
          loops: Animation.Infinite
          duration: Style.duration(Math.max(6000, labelText.implicitWidth * 25))
          from: scrollClip.width
          to: -labelText.implicitWidth
          easing.type: Easing.Linear
        }
      }
    }

  }

  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

    onClicked: function(mouse) {
      if (mouse.button === Qt.MiddleButton) root.togglePlaying(root.primary)
      else if (mouse.button === Qt.RightButton) { if (root.primary && root.primary.canGoNext) root.primary.next() }
      else {
        root.toastOpen = false
        root.popupOpen = !root.popupOpen
      }
    }
    onWheel: function(wheel) {
      var p = root.primary
      if (!p) return
      if (wheel.angleDelta.y > 0 && p.canGoPrevious) p.previous()
      else if (wheel.angleDelta.y < 0 && p.canGoNext) p.next()
    }
    onEntered: {
      if (!root.bar || root.popupOpen || root.toastOpen || !root.primary) return
      var text = root.entries.length > 1
        ? strings.tn("tooltip.more", root.entries.length - 1).arg(root.trackLine(root.primary)).arg(Commons.I18n.formatNumber(root.entries.length - 1))
        : root.trackLine(root.primary)
      root.bar.showTooltip(root, text)
    }
    onExited: if (root.bar) root.bar.hideTooltip(root)
  }

  // ------------------------------------------------------------- artwork tile
  component ArtTile: BorderSurface {
    id: tile
    property var player: null
    property string glyphText: ""
    property bool load: false
    property color fg: Commons.Color.foreground
    property string fontFamily: Style.font.family
    readonly property alias artStatus: art.status

    radius: Style.spacing.labelGap
    color: Style.normalFillFor(fg, Commons.Color.accent)
    borderSpec: Border.controlSpec("normal", fg, Commons.Color.accent)

    // Decoded at drawn size and only while shown.
    SizedImage {
      id: art
      anchors.fill: parent
      anchors.margins: Style.space(2)
      crop: true
      cache: false
      url: tile.load && tile.player && tile.player.trackArtUrl ? tile.player.trackArtUrl : ""
      visible: String(url) !== ""
    }

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      visible: art.status !== Image.Ready
      text: tile.glyphText
      color: tile.fg
      font.family: tile.fontFamily
      font.pixelSize: Math.round(tile.height * 0.45)
    }
  }

  // ------------------------------------------------------------------ cards
  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(380))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Repeater {
        model: root.entries

        Item {
          id: card
          required property var modelData
          readonly property var player: modelData.player
          readonly property string kind: modelData.kind
          readonly property real length: player && player.lengthSupported ? player.length : 0
          readonly property real pad: Style.space(10)
          readonly property string artUrl: popup.visible && player && player.trackArtUrl ? String(player.trackArtUrl) : ""

          // The artwork's most vivid colour, washed across the card.
          readonly property var tint: {
            var list = []
            var colors = quantizer.colors || []
            for (var i = 0; i < colors.length; i++) list.push(colors[i])
            return Model.pickTint(list)
          }
          readonly property color tintStrong: tint ? Qt.rgba(tint.r, tint.g, tint.b, 0.32) : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.05)
          readonly property color tintWeak: tint ? Qt.rgba(tint.r, tint.g, tint.b, 0.08) : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.02)

          width: column.width
          height: inner.implicitHeight + pad * 2

          ColorQuantizer {
            id: quantizer
            source: card.artUrl
            depth: 2
            rescaleSize: 48
          }

          Rectangle {
            anchors.fill: parent
            radius: Style.spacing.labelGap
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop {
                position: 0
                color: card.tintStrong
                Behavior on color { ColorAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } }
              }
              GradientStop {
                position: 1
                color: card.tintWeak
                Behavior on color { ColorAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } }
              }
            }
          }

          Column {
            id: inner
            x: card.pad
            y: card.pad
            width: parent.width - card.pad * 2
            spacing: Style.space(10)

            // Artwork and titles: click to focus the window playing it.
            Item {
              width: parent.width
              height: Math.max(artTile.height, info.implicitHeight)

              Row {
                anchors.fill: parent
                spacing: Style.space(12)

                ArtTile {
                  id: artTile
                  width: Style.space(72)
                  height: Style.space(72)
                  player: card.player
                  glyphText: root.glyphFor(card.kind)
                  load: popup.visible
                  fg: root.fg
                  fontFamily: root.fontFamily
                }

                Column {
                  id: info
                  width: parent.width - artTile.width - parent.spacing
                  spacing: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter

                  Row {
                    spacing: Style.space(6)
                    Text {
                      textFormat: Text.PlainText
                      text: root.glyphFor(card.kind)
                      color: Qt.darker(root.fg, 1.4)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.bodySmall
                      anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: root.kindLabel(card.kind).toUpperCase()
                      color: Qt.darker(root.fg, 1.4)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      font.letterSpacing: 1
                      anchors.verticalCenter: parent.verticalCenter
                    }
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: Model.cleanText(card.player ? card.player.trackTitle : "") || strings.t("untitled")
                    color: root.fg
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.subtitle
                    font.bold: true
                    font.underline: jumpArea.containsMouse
                    elide: Text.ElideRight
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                    width: parent.width
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: Model.cleanText(card.player ? card.player.trackArtist : "")
                    color: Qt.darker(root.fg, 1.3)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    elide: Text.ElideRight
                    width: parent.width
                    visible: text !== ""
                  }
                }
              }

              MouseArea {
                id: jumpArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.jumpTo(card.player, card.kind)
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(2)
              visible: card.length > 0

              PanelSlider {
                id: seek
                width: parent.width
                bar: root.bar
                minimum: 0
                maximum: Math.max(1, card.length)
                step: 1
                value: card.player ? card.player.position : 0
                enabled: !!card.player && card.player.canSeek
                onReleased: function(v) { if (card.player && card.player.canSeek) card.player.position = v }
              }

              Item {
                width: parent.width
                height: positionText.implicitHeight

                Text {
                  id: positionText
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  text: Model.formatTime(seek.dragging ? seek.liveValue : (card.player ? card.player.position : 0))
                  color: Qt.darker(root.fg, 1.4)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.features: { "tnum": 1 }
                }
                Text {
                  textFormat: Text.PlainText
                  anchors.right: parent.right
                  text: Model.formatTime(card.length)
                  color: Qt.darker(root.fg, 1.4)
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.features: { "tnum": 1 }
                }
              }
            }

            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(6)
              // Transport controls keep previous, play, next in every language.
              LayoutMirroring.enabled: false
              LayoutMirroring.childrenInherit: true

              Button {
                iconText: root.previousGlyph
                tooltipText: strings.t("previous")
                foreground: root.fg
                enabled: !!card.player && card.player.canGoPrevious
                opacity: enabled ? 1.0 : 0.4
                onClicked: card.player.previous()
              }

              Button {
                iconText: card.player && card.player.isPlaying ? root.pauseGlyph : root.playGlyph
                tooltipText: strings.t("playPause")
                foreground: root.fg
                horizontalPadding: Style.spacing.panelGap
                iconSize: Style.font.iconLarge
                enabled: !!card.player && (card.player.canTogglePlaying || card.player.canPlay || card.player.canPause)
                opacity: enabled ? 1.0 : 0.4
                onClicked: root.togglePlaying(card.player)
              }

              Button {
                iconText: root.nextGlyph
                tooltipText: strings.t("next")
                foreground: root.fg
                enabled: !!card.player && card.player.canGoNext
                opacity: enabled ? 1.0 : 0.4
                onClicked: card.player.next()
              }
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------ now playing
  // A passive card under the widget for a few seconds after the track
  // changes; hovering keeps it, clicking opens the full card.
  PopupCard {
    id: toast
    anchorItem: root
    bar: root.bar
    owner: toastKey
    triggerMode: "hover"
    open: root.toastOpen
    contentWidth: toast.fittedContentWidth(Style.space(300))
    contentHeight: toast.fittedContentHeight(toastRow.implicitHeight)

    Row {
      id: toastRow
      width: parent.width
      spacing: Style.space(10)

      ArtTile {
        id: toastArt
        width: Style.space(48)
        height: Style.space(48)
        player: root.toastPlayer
        glyphText: root.glyphFor(root.toastKind)
        load: toast.visible
        fg: root.fg
        fontFamily: root.fontFamily
        anchors.verticalCenter: parent.verticalCenter
      }

      Column {
        width: parent.width - toastArt.width - parent.spacing
        spacing: Style.space(2)
        anchors.verticalCenter: parent.verticalCenter

        Text {
          textFormat: Text.PlainText
          text: strings.t("nowPlaying").arg(root.kindLabel(root.toastKind)).toUpperCase()
          color: Qt.darker(root.fg, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.letterSpacing: 1
          elide: Text.ElideRight
          width: parent.width
        }
        Text {
          textFormat: Text.PlainText
          text: Model.cleanText(root.toastPlayer ? root.toastPlayer.trackTitle : "") || strings.t("untitled")
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: true
          elide: Text.ElideRight
          width: parent.width
        }
        Text {
          textFormat: Text.PlainText
          text: Model.cleanText(root.toastPlayer ? root.toastPlayer.trackArtist : "")
          color: Qt.darker(root.fg, 1.3)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
          width: parent.width
          visible: text !== ""
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        root.toastOpen = false
        root.popupOpen = true
      }
    }
  }
}
