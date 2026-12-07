// Pure logic for the YouTube widget: which MPRIS players are YouTube or
// YouTube Music, and how their times read. No QML here, so node can test it.
//
// Chromium-based browsers publish no page URL over MPRIS, so a player is
// recognised by the evidence it leaves elsewhere: a URL in its metadata when a
// browser does send one, a YouTube image host for its art, or a window whose
// title carries the playing track next to "YouTube" / "YouTube Music".

var MAX_TITLE = 300

function lower(value) {
  return String(value === undefined || value === null ? "" : value).slice(0, MAX_TITLE * 2).toLowerCase()
}

// "youtube", "music" or "" for a URL.
function kindForUrl(url) {
  var u = lower(url)
  if (!/^https?:\/\//.test(u)) return ""
  var host = u.replace(/^https?:\/\//, "").split(/[\/?#:]/)[0]
  if (host === "music.youtube.com") return "music"
  if (host === "youtu.be" || host === "youtube.com" || /\.youtube\.com$/.test(host)) return "youtube"
  return ""
}

// Art served straight from Google's image hosts (Firefox passes these through;
// Chromium hands over a temp file instead, which says nothing).
function kindForArt(artUrl) {
  var u = lower(artUrl)
  if (!/^https:\/\//.test(u)) return ""
  var host = u.replace(/^https:\/\//, "").split(/[\/?#:]/)[0]
  if (/(^|\.)ytimg\.com$/.test(host)) return "youtube"
  if (/(^|\.)googleusercontent\.com$/.test(host) || /(^|\.)ggpht\.com$/.test(host)) return "music"
  return ""
}

// What a window says it shows: "music", "youtube" or "".
// Browser tabs read "<title> - YouTube - Google Chrome"; Omarchy web apps carry
// the site in their class, e.g. "chrome-music.youtube.com__-Default".
function kindForWindow(title, appId) {
  var t = lower(title)
  var a = lower(appId)
  if (t.indexOf("youtube music") !== -1 || a.indexOf("music.youtube.com") !== -1) return "music"
  if (/(^|\s[-–—|]\s)youtube(\s[-–—|]\s|$)/.test(t) || a.indexOf("youtube.com") !== -1) return "youtube"
  return ""
}

// The kind of one player given the open windows ([{ title, appId }]) and what
// it was last known to be. Fresh evidence wins over the remembered kind, so a
// browser that switches tabs from YouTube to YouTube Music is followed.
function classify(player, windows, remembered) {
  if (!player) return ""

  var meta = player.metadata || {}
  var byUrl = kindForUrl(meta["xesam:url"])
  if (byUrl) return byUrl

  var byArt = kindForArt(player.trackArtUrl)
  if (byArt) return byArt

  var track = lower(player.trackTitle).trim()
  var list = Array.isArray(windows) ? windows : []
  if (track.length >= 2) {
    var found = ""
    for (var i = 0; i < list.length; i++) {
      var w = list[i]
      if (!w || lower(w.title).indexOf(track) === -1) continue
      var kind = kindForWindow(w.title, w.appId)
      // YouTube Music outranks YouTube when both windows mention the track.
      if (kind === "music") return "music"
      if (kind) found = kind
    }
    if (found) return found
  }

  return remembered === "music" || remembered === "youtube" ? remembered : ""
}

function playerKey(player) {
  if (!player) return ""
  return String(player.dbusName || player.identity || "")
}

// Playing first, then YouTube Music before YouTube, then by title.
function compareEntries(a, b) {
  var ap = !!(a.player && a.player.isPlaying)
  var bp = !!(b.player && b.player.isPlaying)
  if (ap !== bp) return ap ? -1 : 1
  if (a.kind !== b.kind) return a.kind === "music" ? -1 : 1
  return lower(a.player && a.player.trackTitle).localeCompare(lower(b.player && b.player.trackTitle))
}

// Seconds as "m:ss", or "h:mm:ss" past an hour.
function formatTime(seconds) {
  var s = Math.floor(Number(seconds))
  if (!isFinite(s) || s < 0) s = 0
  var h = Math.floor(s / 3600)
  var m = Math.floor((s % 3600) / 60)
  var sec = s % 60
  var ss = (sec < 10 ? "0" : "") + sec
  if (h > 0) return h + ":" + (m < 10 ? "0" : "") + m + ":" + ss
  return m + ":" + ss
}

// Display text from a player, bounded so a hostile page title cannot blow up
// the bar. It is drawn as plain text everywhere.
function cleanText(value) {
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[\u0000-\u001f\u007f]+/g, " ").trim()
  return s.length > MAX_TITLE ? s.slice(0, MAX_TITLE - 1) + "…" : s
}

// The window to focus for a player: the one showing its track on the right
// site, then any showing its track, then the site's own window (a web app or a
// browser whose active tab is that site). -1 when nothing fits.
function windowIndexFor(player, kind, windows) {
  var list = Array.isArray(windows) ? windows : []
  var track = lower(player && player.trackTitle).trim()
  var anyTrack = -1
  var anyKind = -1
  for (var i = 0; i < list.length; i++) {
    var w = list[i]
    if (!w) continue
    var wKind = kindForWindow(w.title, w.appId)
    var hasTrack = track.length >= 2 && lower(w.title).indexOf(track) !== -1
    if (hasTrack && wKind === kind) return i
    if (hasTrack && anyTrack < 0) anyTrack = i
    if (wKind === kind && anyKind < 0) anyKind = i
  }
  return anyTrack >= 0 ? anyTrack : anyKind
}

// The artwork colour to tint a card with: the most vivid of the quantized
// colours ({ r, g, b } in 0..1), skipping near-black and near-white, which
// would only grey the card. null when none qualifies.
function pickTint(colors) {
  var list = Array.isArray(colors) ? colors : []
  var best = null
  var bestScore = -1
  for (var i = 0; i < list.length; i++) {
    var c = list[i]
    if (!c) continue
    var r = Number(c.r), g = Number(c.g), b = Number(c.b)
    if (!isFinite(r) || !isFinite(g) || !isFinite(b)) continue
    var max = Math.max(r, g, b), min = Math.min(r, g, b)
    if (max < 0.12 || min > 0.92) continue
    var saturation = max === 0 ? 0 : (max - min) / max
    var score = saturation * 0.75 + max * 0.25
    if (score > bestScore) { bestScore = score; best = { r: r, g: g, b: b } }
  }
  return best
}

// One frame of cava's raw ASCII output ("12;80;33;") as levels in 0..1, at
// most `count` of them. Anything else yields an empty list.
function parseLevels(line, count, maxRange) {
  var out = []
  var parts = String(line || "").split(";")
  var max = maxRange > 0 ? maxRange : 100
  for (var i = 0; i < parts.length && out.length < count; i++) {
    if (parts[i] === "") continue
    var n = parseInt(parts[i], 10)
    if (!isFinite(n)) return []
    out.push(Math.max(0, Math.min(1, n / max)))
  }
  return out
}

// Whether a rebuilt track title is a change worth announcing: the player was
// seen before with a different, non-empty title and is playing now. Browsers
// blank the title mid-skip, so blank titles never count.
function isTrackChange(previousTitle, title, playing) {
  return !!playing && !!title && !!previousTitle && previousTitle !== title
}

if (typeof module !== "undefined") {
  module.exports = {
    windowIndexFor: windowIndexFor,
    pickTint: pickTint,
    parseLevels: parseLevels,
    isTrackChange: isTrackChange,
    kindForUrl: kindForUrl,
    kindForArt: kindForArt,
    kindForWindow: kindForWindow,
    classify: classify,
    playerKey: playerKey,
    compareEntries: compareEntries,
    formatTime: formatTime,
    cleanText: cleanText
  }
}
