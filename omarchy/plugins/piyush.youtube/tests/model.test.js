// Run: node tests/model.test.js
const assert = require("node:assert/strict")
const M = require("../Model.js")

const chrome = (title, artist) => ({ dbusName: "org.mpris.MediaPlayer2.chromium.instance1", trackTitle: title, trackArtist: artist, trackArtUrl: "file:///tmp/.com.google.Chrome.x", metadata: {} })

// Real Chrome evidence: tab title "<video> - YouTube - Google Chrome".
const yt = chrome("Closing the Agentic Loop — Kent C. Dodds", "AI Engineer")
assert.equal(M.classify(yt, [{ title: "Closing the Agentic Loop — Kent C. Dodds - YouTube - Google Chrome", appId: "google-chrome" }]), "youtube")
assert.equal(M.classify(yt, [{ title: "(3) Closing the Agentic Loop — Kent C. Dodds - YouTube", appId: "chrome-youtube.com__-Default" }]), "youtube")

const song = chrome("Blinding Lights", "The Weeknd")
assert.equal(M.classify(song, [{ title: "Blinding Lights - YouTube Music", appId: "chrome-music.youtube.com__-Default" }]), "music")
// Music beats YouTube when both windows mention the track.
assert.equal(M.classify(song, [{ title: "Blinding Lights - YouTube - Google Chrome" }, { title: "Blinding Lights - YouTube Music" }]), "music")

// No evidence: not YouTube (e.g. Spotify web, a podcast site).
assert.equal(M.classify(chrome("Some podcast", ""), [{ title: "Some podcast - Pocket Casts - Google Chrome" }]), "")
// A video *about* YouTube on another site is not YouTube.
assert.equal(M.kindForWindow("How youtube works - Vimeo - Google Chrome", ""), "")
// Background tab: remembered kind holds until there is contrary evidence.
assert.equal(M.classify(song, [{ title: "Gmail - Google Chrome" }], "music"), "music")

// URL / art evidence (Firefox-style).
assert.equal(M.kindForUrl("https://music.youtube.com/watch?v=x"), "music")
assert.equal(M.kindForUrl("https://www.youtube.com/watch?v=x"), "youtube")
assert.equal(M.kindForUrl("https://youtube.com.evil.example/x"), "")
assert.equal(M.kindForUrl("javascript:alert(1)//youtube.com"), "")
assert.equal(M.kindForArt("https://i.ytimg.com/vi/x/hq.jpg"), "youtube")
assert.equal(M.kindForArt("https://lh3.googleusercontent.com/abc"), "music")
assert.equal(M.kindForArt("https://ytimg.com.evil.example/x"), "")

// Untrusted text: control chars stripped, length bounded; markup is kept as
// literal text (every sink is Text.PlainText).
assert.equal(M.cleanText("a\u0000b\nc"), "a b c")
assert.equal(M.cleanText("x".repeat(1000)).length, 300)
assert.equal(M.cleanText('<img src="https://example.invalid/t">'), '<img src="https://example.invalid/t">')

assert.equal(M.formatTime(0), "0:00")
assert.equal(M.formatTime(65.9), "1:05")
assert.equal(M.formatTime(3778.881), "1:02:58")
assert.equal(M.formatTime(NaN), "0:00")

const a = { player: { isPlaying: false, trackTitle: "a" }, kind: "music" }
const b = { player: { isPlaying: true, trackTitle: "b" }, kind: "youtube" }
assert.deepEqual([a, b].sort(M.compareEntries), [b, a])
console.log("ok")

// Window to focus: track + site first, then track, then the site's window.
const wins = [
  { title: "Gmail - Google Chrome", appId: "google-chrome" },
  { title: "YouTube Music", appId: "chrome-music.youtube.com__-Default" },
  { title: "Blinding Lights - YouTube - Google Chrome", appId: "google-chrome" },
]
// Track shown only in a YouTube tab, music web app open: the track window wins.
assert.equal(M.windowIndexFor(song, "music", wins), 2)
assert.equal(M.windowIndexFor(song, "music", [wins[0], wins[1]]), 1)
assert.equal(M.windowIndexFor(song, "youtube", wins), 2)
assert.equal(M.windowIndexFor(chrome("Nothing here", ""), "youtube", [wins[0]]), -1)
assert.equal(M.windowIndexFor(song, "music", [{ title: "Blinding Lights - YouTube Music" }, wins[2]]), 0)

// Tint: most vivid, ignoring black/white/invalid.
assert.deepEqual(M.pickTint([{ r: 0, g: 0, b: 0 }, { r: 1, g: 1, b: 1 }, { r: 0.9, g: 0.1, b: 0.1 }, { r: 0.5, g: 0.45, b: 0.4 }]), { r: 0.9, g: 0.1, b: 0.1 })
assert.equal(M.pickTint([{ r: 0.02, g: 0.02, b: 0.02 }]), null)
assert.equal(M.pickTint([{ r: NaN, g: 0, b: 0 }]), null)
assert.equal(M.pickTint(undefined), null)

// cava frames.
assert.deepEqual(M.parseLevels("0;50;100;200;", 5, 100), [0, 0.5, 1, 1])
assert.deepEqual(M.parseLevels("10;20;30;40;50;60;", 5, 100).length, 5)
assert.deepEqual(M.parseLevels("garbage", 5, 100), [])
assert.deepEqual(M.parseLevels("", 5, 100), [])

// Track-change announcements: only real changes while playing.
assert.equal(M.isTrackChange("A", "B", true), true)
assert.equal(M.isTrackChange("A", "B", false), false)
assert.equal(M.isTrackChange(undefined, "B", true), false) // first sighting
assert.equal(M.isTrackChange("A", "", true), false)        // blank mid-skip
assert.equal(M.isTrackChange("A", "A", true), false)
console.log("ok (round 2)")
