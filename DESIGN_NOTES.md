# Design notes

Hard-won findings that are not obvious from the code. Mostly about the stream
player, which fights a moving target.

## Backends (since 2026-10-28)

streamed.pk, which the apps were built on, closed on 2026-10-28: its API
redirects to a closure page and its embed.st players answer 404. Sites like it
come and go, so the apps now keep the site behind an adapter, and moving to
another is a new adapter plus one line of config.

**Where things stand.** ppv.st is the backend. The closure page recommended
it, and of the five it listed it was the only one with everything we used:
a JSON API (`https://api.ppv.st/api/streams`), all sports, 24/7 channels (NFL
Network, Fox Cricket, Willow...), posters and viewer counts, and several feeds
per game. Its players are built like embed.st's (a JW Player bundle, a
WebAssembly lock, a POST to `/fetch` for the link, playlists under
`secure/<token>/`, segments on the same CDN), so the player work below carries
over. Its API says "Interested in using our API? Contact us": not a ban.
Surveyed and not used: streamfree.top (an open, documented API, embedding
allowed, but scheduled games only, no 24/7 channels: the best second
adapter), thedaddy.pk (no API, the schedule only in its page), pitsport.st
(private API, motorsport only), timst.top (not answering). streamed.pk's
adapter was removed: git history has it, and the notes below keep what it
taught (its API notes are now history).

**When the site answers with an error,** the lists say "Couldn't reach the
stream site." (`playerText.siteUnreachable`) with the status, e.g. "(HTTP
502)", and Retry; the TV the same, with "Press OK to retry." The server's
own error page isn't shown: a 502 from ppv's nginx went on screen as raw HTML
(2026-11-01, desktop Home).

**The layers.**
- **The app's own models** (`lib/src/api/models.dart`; on the TV the same
  field names in BrightScript associative arrays): Sport (id, name), Match
  (id, title, sport, start, poster, teams, the refs its streams come from,
  viewers), Stream (source, number, language, HD, viewers, embed address).
  Screens, recents, remembered quality, the streams row and fallback only
  ever see these. A start time of 0 still means a 24/7 channel.
- **One adapter per backend** (`lib/src/api/<name>_backend.dart`; on the TV
  `roku/app/source/backend_<name>.brs`): the site's API to those models, and
  that site's embed quirks (how its pages hand over the player, which hosts
  its playlists use). Translation only: nothing about screens.
  On the TV, screens ask ApiTask for addresses like `backendUrl("live")`
  (`backend:live`); ApiTask fetches the site once however many lists ask, and
  the adapter (`ppvConvert`, through `backendConvert` in `backend.brs`) turns
  the answer into the JSON the screens already parsed, off the render thread.
  So the screens kept their parsing; only the addresses changed.
- **The choice**: `"backend"` in `shared/app_data.json`, read by all three
  apps, with per-backend data beside it (sport names and icons by the site's
  category, source order). A switch is that line and a release; nothing in
  the app's settings.
- **Saved data per backend**: recents, remembered quality and failed marks
  are kept under the backend's name, so a switch starts them afresh rather
  than offering the old site's matches and links.
- **Shared test data**: recorded API answers per backend
  (`shared/fixtures/<name>/`) and the models they must become
  (`expected.json`), checked by `test/backend_fixtures_test.dart`
  (`UPDATE_FIXTURES=1` rewrites it after a deliberate change). The TV's
  adapter must match it too: checked by hand for now (the TV runs
  BrightScript only on the device).
- **Streams are named by their source**, which for ppv.st is the broadcaster:
  lists group by it (`ESPN`, then its streams), and a stream is "ESPN", or
  "ESPN 2" for a source's second. **The player's overlay (header, streams
  row) should show the most telling thing the site says about a feed**
  ("NFL Network (ESPN)", "Fox", "Kayo"). Short labels are fine in the
  streams list, where the details sit beside them: streamed.pk's "admin" and
  "golf" were fine there, but the overlay showed only those and never the
  description. On ppv.st the broadcaster is the source, so it reaches the
  overlay as is; the user liked that (2026-10-28). A future site whose
  sources are bare labels should get its feed details into the overlay too.
- **Team badges**: a team's `badge` is an id only the backend reads
  (`Backend.badgeImage`; `badgeImage` in `common.brs` on the TV), so a site
  with real per-team badges fills it directly. A site without them can name a
  logo on the game's poster instead: `logo<n>:<poster>`, cut out at
  `logoCrops[n]` in the backend's config (left, top, width, height as
  fractions of the poster, for the title's first and second team), filling
  the badge's disc. Without either, the badge shows the sport's icon.
  On the TV the circles are images, and the 128 px one scaled down lost its
  soft edge (jagged), so `make_assets.py` also draws the disc at each size it's
  shown (12, 44, 52, 64, 80; `discUri`), and a picture clipped to the circle
  (cut logo, poster) hides the light disc under it: its edge's half-covered
  pixels let the disc through as a thin broken white ring (2026-11-04). Flutter
  clips at the exact size with smoothing and draws no disc under a cut logo,
  so the phone and desktop never had either.

**ppv.st in the models.** One request lists every event by category; the
adapter keeps it a minute and answers every list from it (live: started and
not ended, or `always_live`; popular: by `viewers`, which every event has, as
a string, upcoming ones too: people waiting, shown on their cards, which
streamed.pk never gave). A sport's list puts every game with a count first,
most-watched first, started or not (since 2026-11-08, all three apps; the
phone and desktop didn't sort it at all before): a big crowd before the
scheduled start means the feed is already up (RedZone had ~2,000 at 12:5x and
sat last until ppv called it live at 1:00), and games hours off have a
handful, so they sink anyway. Home's Popular stays live-only. Category names map to our sport ids and icons through the config
("American Football" -> american-football, "Football" -> football (soccer),
"Ice Hockey" -> hockey, "24/7 Streams" -> other). An event's streams are its
`iframe` and each of its `substreams`, named by broadcaster (`source_tag`:
ESPN, ABC, SkyCast), language from `locale`. Since 2026-10-31 each
broadcaster's feed comes twice, "HD | ESPN" and a 540p copy "SD | ESPN": the
prefix sets the HD/SD badge and is cut from the name, so both list under ESPN
as Streams 1 and 2. A name without one counts as HD, as every feed did
before: the site gave no quality, and the ones we played measured 1080p60
(not a survey of every feed). No team badges, but every game
poster checked (17 leagues, 2026-10-28) has the same layout: the first-named
team's logo centered at a quarter of the width, the league's in the middle,
the other team's at three quarters, so the badges are cut from it
(`logoCrops`). If odd crops turn up, other options were ESPN's logos (by
league and team name) or the poster behind the card. Channels and events
without two teams show the poster in the disc. `tag` is the league (College
Football, NFL).

## The stream player does not use the site's player

`StreamPlayerScreen` loads an `embed.st` embed page in a `WebView`, but it does
**not** let that page play the stream. Instead `_takeoverJs` waits for the page
to fetch its HLS playlist, then throws the page away and runs our own
`<video>` + [hls.js](https://github.com/video-dev/hls.js) against the same URL.

### Why

As of 2026-09-20, `embed.st` serves the WebView a working, signed HLS URL and
then its own player bootstrap gives up and replaces `document.body` with:

> Remove sandbox attributes on the iframe tag

The message is misleading — nothing is sandboxed, and it is painted by the
site's own obfuscated bundle (appended to `strmd.b-cdn.net/js/bundle-jw.js`,
with a WASM component at `strmd.b-cdn.net/js/wasm/lock.{js,wasm}`). The same
page plays fine in a desktop browser, so something about Android WebView trips
it. The bundle is LZString-packed behind a virtualised obfuscator and the exact
check was never isolated.

What matters is that **the gate happens after the playlist URL is handed over**,
so we do not need to defeat it — we just need to ignore the site's player.

### Things that were ruled out, so don't retry them

All tested against a live WebView over the Chrome DevTools Protocol (see
below), not guessed at:

| Theory | Test | Result |
| --- | --- | --- |
| `window.open()` returns `null` in WebView | shimmed to a stub, then to a real `iframe.contentWindow` | still blocked |
| User agent contains `wv` | `Network.setUserAgentOverride` to a clean Chrome UA | still blocked |
| Mixed content blocked by default | `setMixedContentMode(alwaysAllow)`, verified an http iframe then loaded | still blocked |
| Our `onNavigationRequest` aborting the page's `/ad.html` subframe | allowed non-main-frame navigation | still blocked |
| WebView fingerprint | spoofed `window.chrome`, `navigator.plugins`, `mimeTypes`, `pdfViewerEnabled`, `Notification`, `userAgentData` | still blocked |

The `ERR_ABORTED` you will see on `embed.st/ad.html` is a *symptom*, not a
cause — the page removes that iframe itself after 9s.

## The playlist is gated on Chrome's TLS handshake

The signed `lb*.strmd.st/secure/<token>/…/playlist.m3u8` returns **403** to
anything that isn't Chrome. Established 2026-09-24 by elimination: the exact
header set the browser sends (captured over CDP, including `sec-ch-ua`), from
the same PC, still got 403 from curl; there are no cookies and the server only
speaks HTTP/1.1. `curl_cffi` impersonating **Chrome or Edge gets 200**, Safari
gets 403 — so nginx is checking the TLS handshake fingerprint. It also wants
`Origin`/`Referer: https://embed.st`. A request from inside the embed page (a
real Chrome, correct origin) passes, which is why every player we have fetches
it from there.

The segments are *not* gated: they live on TikTok's image CDN as signed
`…~tplv-tiktokx-origin.image` URLs that anything can download. Each is a
**42-byte fake WebP header** (`RIFF…WEBPVP8L…EXIF`) followed by plain MPEG-TS;
hls.js scans past the junk, most native players don't. A 4-second segment
is ~3.6 MB (1080p60 H.264 + AAC).

Not always, though: on 2026-10-10 golf's ABC HD stream served its segments from
`lb18.strmd.st/m/…`, which refuses (403) anything without `Referer` or
`Origin: https://embed.st` (tested with curl: either header alone gets 200).
The phone and desktop fetch from inside the page, so they send it anyway; the
Roku's segment downloads now send both too (TikTok's CDN doesn't mind them).
Before that the TV stalled on every segment and took ~3 minutes of reconnects
to fall back. A stream whose first two segments are both refused is now given
up at once (no reconnects), so falling back takes ~10 s.

## Hiding the notice

Two layers, both needed:

1. A Flutter `ColoredBox` over the `WebViewWidget` until the page reports back.
2. `hidePage()` in `_takeoverJs`, which injects `html{visibility:hidden}`.

Layer 1 alone is not enough: the WebView is a platform view, and the page leaks
through the Flutter overlay for roughly one frame. This was verified by taking
raw `adb shell screencap` frames and counting pure-red pixels in the top band of
the screen — with only layer 1, exactly one frame in ~14 showed the notice.

> Watch out when checking this: count red only in the **top** ~260 rows. Video
> content in the middle of the screen is full of red (e.g. Chiefs jerseys) and
> will give you false positives.

The cover lifts on the `<video>`'s own `playing` event, not when our player is
built. Between the two, Android's WebView paints its default poster (a huge grey
play button) for about a second; the video also gets a transparent 1x1 `poster`
so that placeholder never shows. If autoplay is refused, the cover still lifts
once frames have been buffered for ~5s. To check, `adb shell screenrecord` the
start of a stream and tile the frames with ffmpeg (`fps=4,tile=12x8`).

## Source coverage

Tested on one live NFL game, 2026-09-20:

| Source | Result |
| --- | --- |
| `admin`, `delta`, `foxtrot` | play at real time, 1080p where offered |
| `golf` | **not supported** — see below |
| `hotel` | found a playlist that never started; may just be a dead feed |

### Nested-iframe sources

`golf` nests the real player two cross-origin iframes deep
(`embed.st/embed/golf/…` → `rockystream.st/source/streamed1.php` →
`embed.st/embed/ingest/…`). `runJavaScript` only reaches the main frame, so the
takeover script cannot see that playlist. Note the red notice you see for `golf`
is rendered *inside* the inner frame, not the top document — checking
`document.body` for it there will tell you nothing.

**Golf plays (2026-09-30), on all three apps.** The inner page is an ordinary
embed.st player page, and opened directly (not framed) it requests its playlist
like any other source's; the notice only appears because it's framed. The apps
follow the embed page's first cross-site `<iframe>` (the middle page, fetched
with the embed page as Referer), decode the inner address from its
`atob("…")`, and play that page instead: `StreamedApi.innerPlayerUrl` on
phone/desktop (`_playInner` loads it in place), `playerPageUrl` in
`streamlink.brs` on the Roku (the server's Chrome opens it; the background
link-refresher reuses it). The stream keeps its golf embed URL everywhere else
(quality, recents, fallback).

**By what the page does, not by source (1.0.124).** Until then only sources
marked `nested` in `shared/app_data.json` (golf) were looked into, before the
page loaded. Now any page that has no playlist after 2 s and puts a player
(not its 1x1 `/ad.html`) in a frame from another site gets the same treatment:
the page script posts `nested` and the app plays the inner page
(phone/desktop); `findPlaylist` checks the frame and navigates to it (Roku).
So a source that starts nesting is covered, and the `nested` list is gone.
Golf starts ~2 s later than before (tested 2026-10-16: the phone played ~8 s
after "nested", the TV 8 s after loading the embed page). If no inner page is
found, the page still reports `blocked` after 10 s as before.

The earlier notes here said the inner pages were "gated too" and parked golf as
hard; that was a guess from the notice showing inside the frames, never tried.
Worth remembering: test the assumption before parking something as hard.

### Gotcha: innerText vs textContent

`pageGaveUp()` must use `textContent`, not `innerText`. We blank the page with
`visibility:hidden`, and `innerText` is layout-aware, so it returns an empty
string for hidden content and the notice is never detected.

## API notes

Checked 2026-09-20 against live data, which does not always match `/docs`.

### Undocumented but useful

- **`viewers` on every stream row** (`/api/stream/{source}/{id}`). Not in the
  published `Stream` interface, but present on 31/31 sampled rows. Parsed as
  nullable in case it disappears.
- **`/api/matches/live/popular-viewcount`** — normal match objects plus a
  match-level `viewers` total. Only returns the top few live matches, so most
  matches have no count. They are the biggest by a wide margin though: when
  measured, the lowest covered match had 342 viewers and the highest uncovered
  had 31. That gap is why sorting by it does not bury anything.
- **`/api/matches/featured`** — 12 curated matches, all `popular: true`, a
  subset of `/api/matches/all/popular`. Mixes live and upcoming (4 live, 8
  upcoming when sampled). Unused; would be the app's first upcoming view.

### Traps

- **`/api/matches/all-today` is not today.** It returns byte-identical ids to
  `/api/matches/all`; only 18 of its 99 rows were actually today. The
  client-side filter in `_applyTodayOnlyFilter` is more correct — don't "simplify"
  it to this endpoint.
- **The docs' source list is stale.** It names alpha, bravo, charlie, delta,
  echo, foxtrot, golf, hotel, intel and omits `admin`. Live data across 15
  sports / 99 matches only ever had **admin, delta, foxtrot, golf, hotel**.
  Descriptions for the absent ones are kept in `shared/app_data.json` because
  sources have come and gone before.
- **Source descriptions are not in the API at all** — they are scraped by hand
  from the watch pages, and they do change wording.
- **The "popular" toggle means popular *and live*** by construction:
  `_loadBySportFor` intersects the sport list with `/api/matches/live/popular`.
  `/api/matches/{sport}/popular` would be one request instead of two but
  includes upcoming matches, which is a different thing. Deliberate.
- **The lists disagree about a game's sources.** On 2026-10-10 Alabama-Georgia
  had admin and golf on `/api/matches/all` and the football list but admin only
  on `/api/matches/live`, while Oklahoma-Texas had admin only on the live one;
  both kept changing for the rest of the evening. Golf's stream was real (600+
  viewers). So wherever a game's streams load (the game page, the player's row
  and falling back), its sources are those of the list it came from plus the
  live and full lists' (`currentSources` / `mergeSources`). The player had used
  the full list alone and its row lost all four admin streams. On the TV the
  merge happens when the game list loads, since one screen handles every list.

## Theming

Palette and the theme-mode preference live in `lib/src/theme.dart`. The dark
theme is a grey (`#22252A`), not black, and contrast was checked rather than
eyeballed: body text ~12:1 on the background, secondary text ~9:1, and every
accent at least 3:1 (most above 4.5:1) in *both* themes. `adaptiveColor` exists
because an accent that reads well on dark is usually too pale on light.

To re-check after changing a colour, sample the rendered pixels rather than
trusting the constants:

```bash
adb exec-out screencap > frame.bin   # raw RGBA, easy to sample in a script
```

### Spinners

A loading spinner that has the screen to itself sits in the screen's true
centre, on every app; titles, headers and status text fall around it, and never
move it. (Centred in the space under a title it looks low; centred together
with the text under it, it looks high when the text is there and jumps when it
isn't.) Phone and desktop use `ScreenSpinner`, which makes up for the app bar;
the Roku puts it at 960×540. On phone the Home spinner lands where the splash
icon was, so the hand-off doesn't jump. Spinners inside a panel (the Roku's
streams beside the list) centre in the panel.

### The splash screen cannot follow the in-app theme

`android/app/src/main/res/values{,-night}/` already give the launch screen a
light and dark colour, so it follows the **system** setting for free. It cannot
follow the in-app override: Android paints it from the manifest theme before
Flutter — and therefore SharedPreferences — exists. Someone running system-light
with the app forced to dark will see a light splash. This is why the colours in
`values/colors.xml` are kept in sync with `theme.dart` by hand; the only real
fix would be reading the pref in `MainActivity` natively, which still cannot
change the very first frame.

## Keeping the apps in sync

There are two code bases, Flutter (phone and desktop) and BrightScript (Roku),
so nothing can be shared as code. Two things keep them from drifting:

**Shared data.** Anything both apps need to agree on lives once, in
`shared/app_data.json`: sport display names (Soccer, Football) and icons, the
stream sources in ranked order with their descriptions, and the colours. After
editing it, run `python shared/generate.py`, which writes
`lib/src/generated/app_data.dart` and `roku/app/source/generated/app_data.brs`,
and commit all three. `roku/tools/make_assets.py` draws the Roku's sport icons
from the same icon names, looking their codepoints up in Flutter's own
`icons.dart`. The release workflow runs `generate.py --check` first and stops
if the generated files are stale. (Before this, three of the nine source
descriptions had quietly drifted apart.)

It's generated code rather than each app reading the JSON because a Flutter
release build strips unused icons from the icon font, which needs the icons to
be constants.

**The parity table.** When a user-visible change lands in one app, it lands in
the others or is added here as a deliberate gap.

| Feature | Android | Windows | Roku |
| --- | --- | --- | --- |
| Home: live counts, Most watched, all sports | yes | yes | yes |
| Live, Popular and each sport's games | yes | yes | yes |
| Favorite teams | yes | yes | no |
| Search and filters (today, popular, sport chips) | yes | yes | no: no text entry worth using on a remote |
| Games beside the chosen game's streams | no: games, then streams | yes (wide windows) | yes |
| Quiet background refresh | on returning to the app, and on Back to any screen | every minute idle, on returning or window focus, and on Back to any screen | every minute idle, and back to Home or from a stream (until 1.0.111 these waited for data 30 s old on phone/desktop, a minute on the TV) |
| Refresh by hand | pull down | refresh button; no pull (a trackpad's scroll counts as a drag, so scrolling past the top refreshed) | none: the quiet refresh covers it |
| App bar while the list scrolls under it | tinted (Material's default) | stays flat: inside the inset frame a tinted bar is a floating box | n/a |
| Streams grouped by source, best first, described | yes | yes | yes |
| Measured quality on played streams' rows | yes, and "adaptive" when the source has more than one quality (it may play lower or higher another time) | same | yes; never adaptive: the TV plays the best feed only |
| A stream that recently failed | "Failed 12 min ago" where its quality goes, for an hour or until it plays; last in the row and when falling back | same | same; on the row's card the note and the language are on separate lines |
| Which of a source's qualities plays | the best to start (see the weak-connection row) | same | the best, never switched |
| A stuck segment download | second copy after 4 s if nothing is arriving | same | second copy after 4 s |
| Title bar with the game and quality in the player | from the start, and after switching streams, until the quality is known; then tap, or the menu; always in debug builds | the same, then mouse movement, or the menu; always in debug builds | the same, and until the picture is up (it reads the quality off the first segment, while the start fill keeps the poster up 10-20 s more: until 2026-11-08 the bar went mid-load), then OK (until 1.0.113 none of the apps held it again after a switch) |
| Title bar, Streams pill and note fade in and out | 150 ms (the note 250); the row fades too when it goes by itself with the title bar, and goes at once when closed by hand | same | same, since 1.0.116 (before, they appeared and vanished); the row's fade since 1.0.117 |
| Player menu button | shows and hides with the title bar | shows and hides with the title bar, fullscreen included; the pointer over the video hides with it, in a window too | no menu: the remote's buttons |
| Streams row in the player (this game's other streams, recent games) | Streams pill with the title bar; tap it; tap away or Back closes | Streams pill; click it; click away or Esc closes | Streams pill with the title bar; Down, then Left/Right, OK; Up or Back closes |
| Quality on a weak connection | steps down a source's separate feeds, or with none, to the game's SD stream; back up only from a "1080p" button offered once the connection holds (hls.js switches both ways where they line up), saying so under a brief spinner; a "Weak connection" note when there's nowhere lower | same | the best feed always |
| A stall mid-stream | the last frame stays up, dimmed (`freezeDimPercent`) with a spinner over it once it has lasted `freezeSpinnerMs` (1 s), while the player heals itself (hops gaps, rejoins live); after 20 s with no progress the app's own screen, "Reconnecting…" / "Waiting for connection…" (until 2026-11-12 nothing showed before that) | same | the same dimmed picture and spinner: it pauses just before running dry because the Roku's player, run dry, blanks the picture instead of keeping it, so the pause is what keeps the last frame up as phone/desktop do; our spinner as soon as the player reports buffering (the Roku's player decides), and the dim and spinner after `freezeSpinnerMs` frozen while it says playing (a hole left by a missed segment); stuck after the source skips ahead, or it skips 30 s or more, or the player asks for nothing for ~10 s while short of picture, it starts again at live (see "Stuck after the source skips ahead") |
| No pause (live streams only; a pause would just fall behind live) | no pause control | no pause control | Play/Pause shows the title bar like the other buttons |
| A stream that fails for good | tries the next like it (HD for HD, SD for SD), then the other kind, then "unavailable" | same | same |
| Reconnecting by itself after a stall or outage | yes | yes | yes |
| A source's server dropping the stream mid-game | fresh link in the background when its playlist fails twice, stops moving, or doesn't answer at all (see "Fresh links without stopping"); reload after 20 s only if that doesn't help | same | fresh link in the background, usually unnoticed; see "Servers that drop a stream" |
| First link doesn't answer | "unavailable" | "unavailable" | two more fresh sessions first |
| Picture-in-picture, now-playing notification | yes (no picture-in-picture on a car's screen) | no | no |
| On an Android TV | yes, the whole app with a remote (see Android TV) | n/a | n/a |
| On a car's screen (Android Auto) | yes, the whole app, moving between the phone and the car as it plays (see Android Auto) | n/a | n/a |
| Fullscreen, keyboard shortcuts, remembered window | no | yes | no |
| Light and dark themes | yes; always dark on a car's screen | yes | dark only |
| Version in Settings | yes | yes | yes |
| Updates | through Obtainium; on an Android TV, itself (see Android TV) | checks only on Home: at start (as soon as the first screen is up; not when started into a stream by a link), when the window gets focus, and on coming back to Home, at most hourly (`updates.checkEveryMinutes`); a version you said "Not now" to waits for the next start (only the buttons answer: a click beside the offer no longer counts as "Not now"); installs itself and restarts | checks at start and hourly, says one is available; installing is up to the user |
| Asks before exiting on Back | no | no | yes: TV convention |
| Needs the Chrome stream server | no | no | yes (see Roku) |
| Viewer count and team logos in the player's title bar | yes: the count asked afresh every `viewersRefreshMs` from the game's own entry (fresher than the list's) | same | same |
| Deep link straight into a stream (`match=<id>&stream=<embed address>`) | `am start ... --es link "..."` (`lib/src/deep_link.dart`) | a command-line argument, `sports.exe "match=..."` | ECP `/launch/dev` or `/input` with `match`, `sport`, `stream` |
| The stream picked offered again after a fallback | no: no stream server to look with, and the quality-up button sits where the offer would (a known difference, to close some day) | no, same | yes: looked for every `tvBackCheckMs` in the background, "… is back · OK to switch", or switched back to by itself when the fallback stalled too (see "The stream picked, back") |
| Saying part of the game was skipped | no: plays through hls.js, which would need its own | no, same | "Skipped 8 s" in the corner for `tvSkipNoteMs`, for `tvSkipNoteSecs` or more |
| A game that has ended | "This game has ended." with Retry once a stream of a game started `endedAfterMinutes` (120) ago stalls or fails and the site no longer lists the game; nothing more tried by itself (see "A game that has ended") | same | same, over the poster: "Press OK to try again, or Back to leave." |
| `golf` streams | play (inner page opened directly) | play | play; since 1.0.123 its segments come through the page (see "Segments only the page may fetch") |

## Android Auto (1.0.119)

The phone app runs on a car's screen, the whole app as it is, not a car
version: Android Auto starts `MainActivity` on a display of its own. The way
in is the one AA Browser uses (github.com/kododake/AABrowser), and it needs
Android Auto's developer settings with **Unknown sources** on; no AAAD.

- **Manifest:** the activity's launcher filter adds `CAR_LAUNCHER` and
  `androidx.car.app.category.NAVIGATION`; `distractionOptimized` on the app
  and the activity; `com.google.android.gms.car.application` pointing at
  `automotive_app_desc.xml` (`media`); `minCarApiLevel` 7; the
  `ACCESS_SURFACE` and `MAP_TEMPLATES` permissions; `resizeableActivity`.
- **`android:appCategory="game"` is what gets it in.** Without a category
  Android Auto's validator logs `Package DENIED; Not allowed native app -1`,
  and with `video` (what Google's parked video apps declare) `... app 2`.
  As a game it's listed. Android Auto then keeps it to parked use by itself,
  despite `distractionOptimized`: once the car is moving it takes the app
  off the screen (back to its home screen; the sound stops, as in the
  background) and won't open it, and once parked it opens again, back on the
  stream at live. Tested with the DHU's `restrict all` / `speed`.
- **One app on one screen.** It's a single activity, so it's on the phone
  or the car, never both. Opening it on the phone moves the activity there
  (a configuration change; it keeps running). Opening it on the car is a
  fresh activity, because Android Auto clears the task, so the app's state
  lives in a cached `FlutterEngine` (`provideFlutterEngine`,
  `shouldDestroyEngineWithHost` false) that the new activity picks up: a
  stream playing on the phone carries on in the car, and back again, with no
  buttons for it.
- **Ending the app.** A finishing activity ends the engine 3 s later unless
  another one has taken it, and only if it's the one using it (the one the
  car replaces is destroyed after its replacement starts; ending the engine
  then crashed the app on the next configuration change, in
  `FlutterJNI.updateDisplayMetrics`). Unplugging closes the activity on the
  car (its display is gone by `onDestroy`): then the engine waits 30 minutes,
  stopped as in the background, so opening the app on the phone returns to
  the stream at live.
- **The video after a move** stayed at the old screen's size, in a corner,
  so the player's web view is rebuilt when it moves (keyed on `screenMoves`);
  the page and the stream carry on. Keyed on `onCarScreen` until 1.0.182,
  which missed a second window on the same car: Android Auto opened the app
  twice within 3 s (2026-12-31 21:00:46, in `dumpsys usagestats`), and again
  on a fresh connection at 21:49:56. Those are the likely moments of that
  night's two reports (sound but no picture; a picture the wrong size), but
  an emulator's second screen (`overlay_display_devices`, `am start
  --display`) played fine either way, before and after. So every new window
  counts (`attached`), and since it gets the app before it has a size, the
  view is made once more when the size has held still for half a second
  (`_settle`, 5 s at most). Rotating, picture-in-picture and folding keep the
  window and don't count; a window's first rotation also sends
  `onCarChanged`, ignored unless the screen really changed. Each settled move
  is in the log ("on the car's screen, 800x400").
- **The `car` channel** tells the app which screen it's on (`isOnCar`,
  `onCarChanged` from `onConfigurationChanged`, `attached` when a new
  activity takes the engine). On the car it's always dark and has no
  picture-in-picture.
- **Fullscreen on the car (1.0.120).** Android Auto gives an app like this
  (its own screen, not templates) only a small bar of its own, a back arrow
  and the app grid; the full bar Maps shows (media, time, notifications)
  isn't on offer. Where the car puts that bar at the bottom (the user's
  Chevy, and the DHU's `default_6in.ini`), it sat over the bottom of the
  video, and the list screens showed two back arrows, ours and Auto's. So on
  the car the app hides the system bars (`immersiveSticky`, re-applied on
  every move, since each is a new window; a swipe from the edge still shows
  Auto's bar), and every screen has our own back: the lists' as before, a ←
  in the player's title bar, and on Home an exit back to Android Auto. The
  phone is unchanged (edge to edge, system back).
- In the background, as on any phone, the stream stops (the web view
  pauses); returning jumps to live.
- **Android Auto connecting or shutting down paused the stream on the phone**
  (1.0.134). It takes the sound (audio focus) as it connects, and briefly
  again as it shuts down; WebView pauses on that and lets go of the sound for
  good, so it stayed paused (2026-10-19, both ends of two drives; seen in
  `dumpsys audio`'s focus history: gearhead's requests, then the app's
  `handleLoss`). The app has no pause of its own (none on screen, in
  picture-in-picture or in a notification), so a pause while the page is
  shown plays on a second later (`playOnAfterPause`, phone and desktop);
  "paused by the system: playing on" in the log.

### Testing it

The desktop head unit (DHU) on the PC, with the Pixel's real Android Auto
over wireless debugging. The emulator's Android Auto is a stub and its
Google APIs image has no Play Store to update it (the Pixel's Play Store needs
API 34).

- DHU **2.1** (`desktop-head-unit-windows-x64_r02.1.zip` from
  dl.google.com/android/repository; it's on the SDK's preview channel).
  2.0, the one `sdkmanager` offers, sat at "Waiting for phone…".
- On the phone: Android Auto settings, ⋮, Start head unit server (developer
  mode first). Then `adb forward tcp:5277 tcp:5277` and
  `desktop-head-unit.exe -c config/default_720p.ini`. The first time, accept
  the new car on the phone.
- The DHU's console takes `tap x y` and `screenshot <file>` (in the car's
  resolution), so it can be driven from a script with a file piped to stdin.
  Check a screenshot after every tap: blind taps landed in Maps and started
  navigation once. `default_6in.ini` (800×480) has the bar along the bottom,
  as in the user's car; `default_720p.ini` has it down the left. Connecting
  often fails every other try ("Waiting for phone…"); start it again.
- The released app and the dev build are both "sports" in the car's
  launcher; check which one opened with `dumpsys activity activities`.
- After reinstalling, opening it on the car can say "This can't be accessed
  on your Android Auto at this time"; OK, and open it again.
- Install the development flavor on the phone (`com.micahmo.sports.dev`):
  debug builds can't replace the released app.

## Android TV

The phone's APK runs on Android TV and Google TV too, as a TV app rather than
a phone app with a remote. `MainActivity` says whether it's a TV
(`FEATURE_LEANBACK`, or the television UI mode) and `loadTv` keeps that as
`onTv` (`lib/src/tv.dart`), once, at startup. No stream server: the web view
plays the streams, as on the phone.

- **Manifest:** `LEANBACK_LAUNCHER` and `tv_banner` put it on the TV's home
  screen; `touchscreen` and `leanback` are declared not required, so one APK
  installs on both.
- **Layout:** a TV is 960 wide, which gives text the Roku's sizes, so nothing
  is scaled. It always lays out side by side (`isWide`), with the Roku's
  margins given as the screen's padding (`TvMargins`): what keeps clear of a
  phone's cutout keeps clear of a TV's edges. Always dark. Home never
  scrolls: the Roku's four sports to a row at its height, shorter and then
  more to a row if there are ever too many. The player's bar has the Roku's
  sizes, and what's over the video sits nearer the sides (`kTvOverlaySide`)
  than the screens' margins do.
- **Every row is its own card** (`CardSegment`), its corners the ring's
  (`kTvCardRadius`). Joined into one card, as on the phone, a row's square
  corners stuck out from under the rounded ring. No line between the list and
  the streams either, as on the Roku; the sport filters, which the Roku
  doesn't have, fade out at the edge instead of running into it (`EdgeFade`).
- **Pages change at once** (`_NoTransition`), as on the Roku: a Chromecast
  visibly struggled to slide them, most of all to and from a stream.
- **Focus:** `FocusInk` is an InkWell that draws the Roku's ring and fill when
  the remote is on it, and scrolls itself toward the middle. Resting on a game
  shows its streams; OK or Right goes to them, Left or Back returns. A screen
  takes its first focus only while nothing's over it: Home, still loading, took
  it from the update offer, and OK opened a list behind it.
- **Updates itself** (`Updater`, shared with Windows): the same offer on Home
  and the same setting. The release's APK is downloaded and handed to
  Android's installer (`installUpdate`, through a FileProvider), which asks
  before installing, and the first time to allow this app to install at all.
  Android refuses an APK signed by anyone else. Phones declare the same
  permission, being the same APK, but never use it. Tested 2026-12-25 from
  offer to reopened app, from a stand-in for GitHub with test-signed builds.
- **Player:** nothing in it takes focus. `_onRemote` handles the keys, with
  the Roku's rules (PlayerScreen.brs, `onKeyEvent`). No menu, notification or
  picture-in-picture.
- **The video is drawn by Android itself** (`displayWithHybridComposition`).
  Copied into Flutter's drawing, the default, a 720p60 game reached the screen
  at 38 fps on a Chromecast with Google TV; drawn by Android it goes to the
  video hardware, at 60. The app's overlays still draw over it. `screencap`
  shows that layer black: judge the picture on the TV, and smoothness with
  `dumpsys SurfaceFlinger --timestats`.

## Windows

The player's web view is `webview_flutter` on every platform: Android's own,
and on Windows WebView2 through `webview_win_floating`, which implements the
same interface (since 1.0.115; before that `webview_windows`). The takeover
script and the `AppPlayer.postMessage` channel are shared.

### Native desktop player (1.0.115)

**Why.** `webview_windows` drew WebView2 off-screen and copied each frame into
a Flutter texture (Windows.Graphics.Capture), out of step with the video, so
60 fps never looked smooth: nothing was dropped (CPU under 30%, the Iris Xe
decoding at ~24%, the video element's counter clean apart from small bursts),
but frames were held unevenly. The same game in Firefox on dprec11 was "night
and day" (user, 2026-10-11), and so was a test build with `webview_win_floating`,
which puts a real WebView2 window over the app.

**The cost: Flutter can't draw over it,** so on Windows the page draws what sits
over a playing video (title bar, Streams pill and row, notes, menu): the app
keeps all the logic and sends what to
show after every build (`_overlay()` → `__appOverlay.render`), and the page
sends clicks back (`ui:pill`, `ui:stream:<i>`, ...). Sizes are the app's logical
pixels scaled as WindowScale scales (window width / 1360); colours from
app_data.json; the app's fonts (Barlow Semi Condensed 600/700, Material Icons)
are handed to the page as data URLs. Matching Flutter, measured against the old
app on dprec11:
- The menu's hamburger is drawn at 22 × 32/56 ≈ 12.6: flutter_speed_dial makes
  a 56 px button and shrinks it to 32, icon and all (13 × 8 px of lines in a
  45 px circle at 1.41x). Its icon stays a hamburger when open (no ✕), and the
  children scale in one after the other (Interval(i/n, 1), 150 ms).
- An icon alone in a round button sits 0.12 em lower than the browser puts it
  (it was 2 px above centre); beside text (the pill) it already matches.
- InkWell's ripple and the 150 ms fades are CSS; the hand cursor over buttons
  is Flutter's own desktop default too.
- In a shadow root, so the site's styles (in force until build() replaces its
  page) can't reach it: they centred the title for a moment.

**Waiting shows only the app's own screen, as on the TV.** Whenever the player
waits (a page loading, from the first stream to a switch, a fallback, Refresh
or a reconnect; a stall; a quality switch; "unavailable"), the web view sits
off-screen and the app's own spinner, text and Retry show, as on the phone and
the TV (where the app always draws its own spinner). It moves into place once
our script has the page and the stream plays (`_reveal()`). The page never
draws a spinner, so nothing hands over: an earlier version drew one in the page
too, and the handover from the app's showed as a flicker, a frozen spinner and
text jumping a pixel or two. Off-screen rather than hidden: a hidden WebView2
drops its picture and shows a moment of black when shown again; off-screen it
keeps drawing, so the picture is there when it moves in. The plugin only places its window when it's laid
out, so the move changes the constraints too (loose off-screen, tight in place),
in one widget shape so the view isn't rebuilt. Found on the way:
- The page-open animation snapshots the new page on Windows, so its spinner sat
  frozen until it ended: the player's route has `allowSnapshotting: false`.
- The site's ad scripts add a transparent full-window layer (`div#dontfoid`,
  z-index max) that ate the first click on the overlay. Once build() has the
  page, everything but our video, overlay and relink frame is hidden.
- WebView2's status bubble (a link's address, bottom left) is turned off.
- Leaving the player: the page fades to black (150 ms), the window moves
  off-screen, then the route pops, so the app's black player screen animates
  out as on a phone (the native window can't take part in the animation).
- Leaving also disposes the native window; otherwise it only hides, and the
  stream plays on, sound and all, until it's garbage-collected.
- The page keeps its last 300 log lines in `window.__appLog`, for reading over
  the debug port (desktop has no log to read).
- **A debug port on a PC that asks for one** (1.0.128): the runner (main.cpp)
  adds `--remote-debugging-port=<n>` when `%APPDATA%\com.micahmo\sports\debug-port`
  holds a port number. Nobody else has the file, and WebView2 listens on that
  PC alone (127.0.0.1), so it's reached over SSH (`ssh -L 9334:127.0.0.1:9333
  dprec11`). dprec11 has it (9333), so the player can be looked at live when
  something shows, without relaunching and losing what's in memory. It lasts
  through updates (the file isn't in the app's folder).

Things that differ from Android and were each found the hard way:

- **The page's own player keeps running.** On Android it gives up (that is the
  sandbox notice); in WebView2 it loads jwplayer, Clappr, hls.js 1.6 and a P2P
  engine (`@swarmcloud/hls`) and starts streaming. Two consequences:
  - `window.Hls` is the page's P2P-patched copy. Building our player on it gave
    corrupt fragment timings (one fragment "lasted" 31,320s) and a live edge
    hours past the buffer, so nothing played. The takeover now always loads its
    own pinned hls.js and keeps a private reference (`OurHls`) — never use
    whatever `window.Hls` happens to be.
  - After we replace the page, its player keeps downloading into a detached
    `<video>`, doubling bandwidth. `jwplayer().remove()` stops it.
  - It also fetches the quality it picked (`high/mono.m3u8`) after the master
    playlist, and the takeover used to take the *last* playlist the page
    fetched, so desktop played whatever the page's player chose. It now takes
    the first, the master, and picks the best feed itself (see below).

- **Autoplay with sound is refused** unless the page itself was clicked, and the
  click lands on Flutter. The Windows runner (main.cpp) adds
  `--autoplay-policy=no-user-gesture-required` to
  `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS` before the app starts, keeping anything
  already there (a debug port).
- **Without DirectComposition** (`--disable-direct-composition`, same place).
  With it, a window snapped to half the screen (958x1120 on dprec11's Iris Xe)
  showed the overlay until it first hid, then never again; clicks didn't bring
  it back either, and maximized was fine. Traced live (2026-11-01): the page
  got the mouse, told the app, the app sent `render(chrome: true)`, and the
  page's own screenshot (CDP) had the title bar and pill, but the screen showed
  only the video; a red box drawn over the picture didn't show either. So the
  page's layer stopped reaching the screen while the video kept its own path.
  Not the window's place (screenX right), not two windows, not a resize, not
  `--disable-direct-composition-video-overlays`. Without DirectComposition it
  works, and it still looked a smooth 60 (about 1% of frames dropped in a
  quiet 30 s); the picture pauses for a moment while the window is resized
  (the page counts as hidden, see playOnAfterPause). Not reproducible over
  Remote Desktop, which has no such video path.
- **The viewer's mute stays** (1.0.129, phone too). Every new player started
  with sound (`play()` set `muted = false`): a switch to another feed (built
  afresh, see "Separate feeds") or a reload unmuted a muted game (2026-10-18,
  RedZone dropping to 540p). The choice is the viewer's alone (M or the menu,
  `_wantMuted`); the page keeps it in `__appWantMuted`, the app hands it to
  each page it loads, and `play()` follows it. The browser muting a refused
  autoplay doesn't count as a choice.
  Each new player also says its mute as it starts (1.0.131): one starting
  with sound sends no change, so after the browser had muted the last one the
  icon said muted over a game playing with sound.
- **Going fullscreen froze the picture.** Taking the window's frame off (and
  putting it back) has WebView2 report the page hidden for ~3 ms, and the
  browser pauses the video; nothing played it again, and the app's watch
  treats a paused video as fine. The page now plays on when it's shown again
  if the pause came while it was hidden (a pause while shown, as from
  Android's picture-in-picture controls, stays). Seen and fixed 2026-10-17
  (1.0.125); the log says "paused while the page was hidden: playing on".
- **The pointer stayed on the picture in fullscreen.** The page sets
  `cursor: none` as the title bar goes, but WebView2 changes the pointer
  without the mouse moving only while it has keyboard focus, and F (pressed
  in the app) leaves focus with Flutter: the arrow stayed, with the page's
  cursor already at none (seen on dprec11 over the debug port, 2026-10-17).
  Hiding the pointer now gives the web view focus first (requestFocus); the
  page hands Esc, M and F back as before.
- **The pointer hides in a window too** (1.0.128), over the video once the
  title bar goes, as YouTube does. The focus it needs (above) is taken only
  while the app is the window in front (`windowManager.isFocused`), never from
  another app the mouse happens to rest beside.
- **Keyboard focus.** Once the video is clicked, WebView2 holds keyboard focus
  and Flutter never sees keys, so the page forwards Esc/M/F as `key:<name>`
  messages.
- **Navigation:** off-site navigations and new windows (ads) are refused by
  the same NavigationDelegate as on Android.

### Playlists and segment downloads (phone and desktop)

**Separate feeds: never handed to hls.js as one.** A master playlist lists a
source's qualities, but on some sources they are **separate feeds**, not
renditions of one stream. Seen on admin streams (2026-09-30): "1080p" in 5 s
segments numbered from 83,350 on tiktokcdn with program-date-time tags, "540p"
in 3 s segments numbered from 2,367 on the site's own host, without them. Every
player assumes a source's qualities line up, so switching between these lands
on the wrong stretch: hls.js replayed the same few seconds over and over. That
was the phone's loop on a 1080p60 source, and 1.0.88 (which handed desktop the
master too) made desktop do it on every admin stream. From 1.0.89 the phone and
desktop played only the best feed, as the Roku always has (`pickMedia`): no
stepping down on a weak connection, and a 12.7 Mbps 1080p60 feed on one bar of
5G never started at all (2026-10-04).

**Adaptive again, safely (phone and desktop, 2026-10-07).** The takeover reads
the master and each feed's playlist once (`readFeeds()`):
- **Feeds that line up** (the same target duration, numbering within 2): hls.js
  gets the master and switches as it likes, as before 1.0.88.
- **Separate feeds:** we switch (`adapt()`, `switchFeed()`), by loading the
  other feed afresh at live, which can't land on the wrong stretch. Down after
  two segments in a row that came in under 110% of real time
  (`player.downPercent`), or at once when a download under way is slower than
  the feed needs while starting (after 6 s) or stalled for 3 s. While
  starting, a download that stalled and has a second copy coming waits for
  that one first (`secondCopyMs`): on 2026-12-31 it went to SD 1.9 s after
  asking for the copy, SD's own first segment took 7.8 s, and HD picked again
  played in 5 s. Each switch is
  a brief spinner saying why ("Weak connection · Switching to 540p…"). A
  reconnect keeps the feed it had stepped down to (the app passes it in);
  opening the stream again, or another, starts from the best.
- **Never back up by itself (1.0.118).** It used to go up once segments had
  come in at 150% of what the better feed needs for a minute straight
  (doubling the wait after an up that didn't hold). But a switch loads the
  feed afresh: a gap in a stream that's playing fine, maybe at a moment that
  matters, and on a phone connection that swings it went 1080 → 540 → 1080
  over and over, a restart each time (2026-10-14, "a lot more buffering than
  normal"). Going down replaces something already failing; going up
  interrupts something that works. A seamless up (the better feed warmed in a
  second player, swapped in once playing) is parked.
- **Offered instead (1.0.118).** Under the same rule the old auto-up used
  (segments in at 150% of what the better feed needs for `upHoldMs` straight,
  doubled after an up that didn't hold) the page tells the app `canup:1080p`,
  and `canup:` when it no longer holds. "1080p available" comes up by
  itself where the notes go and stays (until 2026-12-16 only for 8 s, easy
  to miss, and finding it meant bringing up the title bar to look) until the
  user brings up the title bar and leaves it; from then on, for that stream
  until the next step down, a "⬆ 1080p" button sits left of the Streams pill
  (centred without one) whenever the title bar is up and the offer holds. A
  tap switches up (the brief "Switching to 1080p…" spinner). The pop-up goes
  at once when the title bar comes, so the two never overlap. Left of the
  pill because on a phone the right side runs into the menu button: the
  first build put "1080p available" there, which overflowed into it and drew
  garbled, and the emulator's GPU crashed on it every time (exit 139).
  Desktop draws the same in the page (`aoUp`, `aoUpNote`). Tested: down to
  540p at 4 Mbps; the offer about 70 s after the throttle lifted; a tap
  played 1080p in 2 s.
- **Nowhere lower to go** (one feed, or already the lowest) and stalled on a
  slow download: a "Weak connection" note, once a minute at most. Since
  1.0.118 also when stuck with nothing coming at all, a dead zone (a segment
  download with nothing after 3 s, or the playlist failing to load in the
  last 20 s), as the freeze starts: before, only a slow download counted, so
  in a dead zone the note came as the signal trickled back (2026-10-14).
  **The connection, not the source** (1.0.131, `networkSuspect()`): the note
  and a step down both need the connection to look bad, not just a segment.
  On Wi-Fi, RedZone's server took 4-10 s for 3 s segments while its playlist
  came back in ~100 ms; the app said "Weak connection" and dropped to 540p,
  which stalled anyway (2026-10-18). Suspect: playlist requests with no
  answer at all (an HTTP error is the server answering), most of the last few
  segments barely faster than the feed needs *once they were coming* (a long
  wait for the first byte is the server), the segment under way still
  arriving but slowly (one that went quiet and got a second copy is the
  server: the same line Hedged draws), or nothing back quickly for 5 s.
  Tested with CDP: every segment held 5 s before it was sent, 50 s, no step
  down and no note; a 2 Mbps throttle on 1080p, down to 540p 3.6 s into the
  stall. A server that sends steadily but slowly still looks like a slow line.
  **The offer goes while struggling** (1.0.131): "1080p" was only reconsidered
  as segments finished, and in a weak zone few do: it stayed up over a stuck
  540p, and taken, held 5 s (2026-10-18, phone). Now a slow or stalled
  download, or a stuck picture, withdraws it and restarts its minute. Tested:
  offered, then cut to 30 kbps, withdrawn 7 s later.
  Not while the page is hidden, nor for 5 s after it's shown again (1.0.130,
  `judging()`; the feed switching down waits the same): back from Home on
  Wi-Fi, "Weak connection" was already up (2026-10-18), Android having slowed
  or cut the backgrounded app's network. A download under way is timed from
  the page being shown, and link errors from before don't count.
  Never over the reconnecting spinner, nor in the 30 s after it lifts. Tested
  by holding the web view's requests for 30 s: the note 4 s into the freeze,
  none once it recovered. A stall while
  video is still arriving, however slowly, waits rather than reconnecting
  (starting again only threw away what was coming).
- **No lower feed, but an SD stream (2026-11-01).** ppv's streams have one
  quality each, its 540p copy listed as a stream of its own ("SD | NBC"), so
  on a weak connection there was nowhere to step down to: on the drive home
  every 3 s segment took ~5.3 s for ten minutes, 3 s of picture then a 2 s
  freeze, over and over, at 720p. Now where the step down would go a feed
  lower (two slow segments, a slow download while stuck, stuttering, or
  nothing at all 10 s into the start) and the stream has no lower feed, the
  page asks the app (`lower:<bps>:<height>`), which plays the game's SD
  stream: the same broadcaster's, else the same language's, never one that
  failed lately (`_lowerStream()`). Loaded afresh like a fallback, under the
  brief "Weak connection · Switching to SD…" spinner. The HD stream comes
  back the way a better feed does: the page is told what it needed
  (`__UP_STREAM__`), offers "720p" under the same rule, and the button has
  the app play it again (`upstream`). A stream picked or fallen back to
  forgets it; reconnects keep it; recents keep the HD one, which opening the
  game again starts on. Tested on the emulator (SNF, DevTools throttle 4
  Mbps on the 7 Mbps HD): SD asked for 14 s in, playing 4 s later and smooth
  at 4 Mbps; "720p" offered ~70 s after the throttle lifted, HD playing 5 s
  after the tap. (A page load under DevTools' throttle never finds its
  stream, so it was lifted while SD loaded; on the drive a fresh link's page
  loaded in 6 s on the weak connection.) The offer now goes by the middle of
  the last few segments' rates, not each one: 540p's 1.1 MB segments came in
  at 9-60 Mbps on a fast line, and the odd slow one started the minute over
  every time, so it was never offered.
- **Stuttering counts (2026-11-01).** "Weak connection" and a step down
  waited for one freeze of 3 s or more; 2 s freezes every 5 s never made one,
  and on the drive the note first came four minutes in. Now `weakStalls` (3)
  freezes within `weakStallWindowMs` (30 s), hls.js's stalls and nudges
  however short, count too (still only when `networkSuspect()`), and the
  note stays while they keep coming. Tested: the note at the third freeze,
  16 s into a throttle with nowhere lower to go. The page also logs the
  picture going back ("picture went back …"), for the segment replayed 3-4
  times in dead zones that the log has never shown.
- **Slow to start:** after 20 s (`slowStartMs`) the spinner says why: "Still
  loading · your connection is slow" (a download coming in slowly, or the last
  one was slower than real time) or "… the stream is slow to respond" (nothing
  arriving; "Waiting for connection…" if the site can't be reached). It keeps
  loading; nothing gives up. The old 15 s "never started" restart no longer
  fires while a download is coming in.
- **Nothing at all at the start (1.0.121):** after 10 s with not a byte, the
  stream's lowest feed is tried (ours, or hls.js's lowest level where the feeds
  line up, back to its own choice once a segment is in), once, before the 15 s
  "never started" gives up on the stream and falls back to another. Before,
  1080p that couldn't get anything through on a weak connection went straight
  to another source's SD stream, marked the HD one "Failed", and left nothing
  better to offer later (2026-10-14, in the car). Now it stays on the stream,
  and the "1080p" button can take it back up. A true dead spot costs ~10 s
  more before the fallback. Tested with a proxy on the PC that holds the
  segment host's connections open (`settings put global http_proxy`):
  nothing for 10 s, then 540p, playing 2 s later. (A way back to the stream a
  fallback left was considered and dropped: it should only follow a fallback
  the app made, not one the user picked, which got complicated.)
- Tested on the emulator by throttling the web view's own downloads (DevTools
  `Network.emulateNetworkConditions`, re-applied every 2 s so a reload can't
  drop it; the emulator's `network speed` stalls downloads outright rather
  than slowing them): 4 Mbps went down to 540p in 7 s and back up a minute
  after the throttle lifted; 100 kbps gave the slow-start message; 200 kbps
  (540p needs ~250) gave the note and waited instead of reconnecting. The TV
  stays on the best feed: it has the bandwidth.
- Also fixed on the way: catching up to live only jumps to buffered video (on
  a slow connection it jumped past the end every 10 s, leaving nothing to
  play), and a slow first segment no longer reads as a 20 s stall the moment it
  starts to play (the timer starts when it plays). Progress for the 20 s timer
  is half a second of video over the last 2 s: hls.js's 0.1 s nudges stay
  under it, a slow decoder still counts. The hops and restarts count any
  movement, as before (counting stutter as stuck, 1.0.104, had them firing
  every few seconds on a weak connection).
- When checking playback, check that `currentTime` keeps advancing, not just
  the quality label. The takeover logs what it tells the app (`tell app: …`).

**Racing stuck downloads (phone and desktop).** hls.js fetches one segment at
a time, so one request the server sits on (seen: ~11 s for a 6 s segment) pauses
playback. The takeover wraps hls.js's own segment loader (`hedgedLoader`): a
download still running after 4 s that has received nothing new for a second
gets a second copy, and the first to finish is used, as on the Roku. A download
that is slow but still arriving is left alone, so on a slow phone connection it
doesn't split the bandwidth or spend more data. Tested (desktop, NFL Network)
by holding every third segment request for 12 s through the DevTools protocol:
each was noticed at 4.0 s, the second copy won within 0.2 s, and playback never
paused.

**Fresh links without stopping (phone and desktop, 2026-10-11).** The
playlist link is tied to the network it was fetched on: on 2026-10-11 every
switch between Wi-Fi and cellular broke it (the phone's log: "levelLoadError"
every 3 s), and the player sat through ~25 s of that, stalled and reconnected,
a reload with its own spinner. Now two playlist failures in a row, once the
stream has played, start `linkFailing()`: the page loads again in a hidden,
muted frame, the first playlist it asks for is a fresh link (for the network
the phone is on now), and a wrapper on hls.js's playlist loader
(`relinkedLoader`, and the segment loader too) sends every request for the old
link there. hls.js never sees a new link, so it keeps its buffer and timeline.
Handing it the new link with `loadSource` instead restarted both: a jump back
and a 12 s freeze. Tested on the emulator by blocking the playing link through
the DevTools protocol: single-feed stream, fresh link in 3.1 s and playback
never paused (the position advanced 3 s every 3 s throughout). On admin's two
separate feeds the requests moved to the fresh server (200s), but the emulator
couldn't hold the 8 Mbps feed long enough for a clean run. The source's
numbering matched across links in both feeds (1080p 272,321 → 272,322; 540p
2,209 → 2,210 a moment apart). At most once every 20 s; if it fails, the stall
watch still reconnects as before. (The user's rule since: prefer the seamless
fix over a quick visible one.) The Roku already did the equivalent (a new link
found in the background while it serves the last playlist).

Two more ways in, the same swap (2026-10-11), and a third (2026-11-05):
- **A playlist that doesn't answer at all.** hls.js gives up on a playlist
  after 10 s with no answer and asks again, so its timeouts come 10 s apart,
  never the two within 6 s that start the swap above, and "not moving" is
  only checked when a playlist arrives. A server that stopped answering
  played the cushion down, froze, and reloaded after the 20 s stall. Now the
  first timeout swaps at once, as the TV does at its first unanswered
  playlist. hls.js has already asked again on the old link by then, and
  that request would wait out another 10 s, so once the fresh link is in,
  any playlist request still out is dropped and sent again on it
  (`Relinked.again`). Restarting hls.js's loading instead (`stopLoad`,
  `startLoad`) stuttered a second and brought up "Weak connection" (the
  timeout counts as a network suspect). Tested on the emulator (NFL Network
  540p) by holding the playing link's playlist through the DevTools
  protocol: the timeout came 12 s in, a fresh link on another server 3 s
  later, the cushion's low was 7.6 s and it was back to 17 s at once;
  playback never paused. Before the re-send it fell to 3.4 s.
- **A playlist that stops moving.** No new segment for three segments' time
  (10 s at least) while the playlist still loads: the source's server may
  have stalled while others carry on, and a fresh link often lands on another
  server. Tested by freezing the playing link's playlist through the DevTools
  protocol: noticed at 10 s, a fresh link on another server in 2.9 s, and
  playback never paused.
- **Back online.** When the app's own check sees the network come back
  after a dead zone, it asks the page to swap (`__appPlayer.relink()`) and
  waits 8 s for "playing" before reloading as before. The page's own "online"
  event is wired up too, but didn't fire on the emulator. A swap that finds no
  link (offline) gives up after 10 s, and doesn't count toward the 20 s limit,
  so the next failure after the network returns tries again at once.
  On the emulator the swap fired and found a fresh link in 1.8 s, but that
  stream was stalling on its own, so the app still reloaded after the 8 s; the
  real test is a phone in a dead zone.

**No busy loop offline.** hls.js was told to load again the moment a fatal
network error came in; with no network at all every request failed at once, so
it went round ~80 times a second (1,560 errors in 20 s on the emulator). Now a
second later, and only one pending (13 errors over the same test).

**Frame rate (phone and desktop, as the Roku).** Read from the video's own
PES timestamps in the first segment (`tsFps`, the same method as the Roku's
`tsinfo.brs`): the smallest step between frames, snapped to the nearest of 24,
25, 30, 50 and 60 within 10% (timestamps jitter: a 60 fps feed steps 1530,
1440, 1530 ticks of 90 kHz), and left off the label when near none. It's read
in `hedgedLoader`'s success callback because hls.js hands the segment to its
worker before `FRAG_LOADED`. Until 2026-09-30 the phone listened for
`FRAG_PARSING_DATA`, which hls.js 1.5 never sends, so every frame rate it
showed was the device's decoding speed ("1080p2" on a slow decoder, "70" after
a catch-up burst). Lesson: when two apps compute the same thing, use one
method, and check each actually produces values.

**A cushion in seconds** (phone and desktop, 1.0.136). hls.js started 3
segments behind live, so a source with 3 s segments (admin's RedZone) left
~9 s in hand, and a playlist standing still 11-13 s froze the picture (four
times on 2026-10-18). Starting further back wasn't possible: admin lists only
its last 4 segments (12 s), and a player behind them jumped to live, losing
what it had banked. Now the playlist loader (`longerList`, in
`relinkedLoader`) keeps listing the last 45 s of segments after the source
drops them, as the TV's proxy does (the CDN still serves them; checked a
minute on), and hls.js aims 18 s behind live, or 3 segments if those are
longer (only short-segment sources change, ~9 s further behind live). The list
is per playlist and carries through fresh links (`relinked` maps the old
ones); it starts afresh after a gap in the numbering (segments missed) or a
restart, takes each segment's tags as the source lists them now (the clock tag
goes on whichever segment is first), backs listed discontinuities out of the
discontinuity sequence, and leaves alone playlists with keys, maps, byte ranges
or an end. Tested on the emulator (Willow SD, 3 s segments): 12-15 s buffered
ahead instead of ~9.

**A refused segment is skipped** (1.0.136). On 2026-10-21 admin's segment CDN
refused some segments (403) to any request carrying embed.st as Origin or
Referer, and served them to plain requests (so not the TV, whose proxy sends
neither; a page can't leave its Origin off). hls.js asked for the refused one
again every second until the app reloaded the stream 20 s later, then hit it
again; today's release did the same. Now a segment refused (403, 404) twice is
skipped once the player gets to it: it's next, and under a second is left or
the video has stopped for want of more (it stopped 1.4 s short of the end of
what it had on the emulator, and where hls.js thinks a segment starts can be
as far off). Tested with one segment refused on purpose (CDP Fetch): skipped
3 s after the stall, no reload, played on.

### Streams row and falling back (all apps)

Agreed with the user from mockups (2026-09-30). A tap, mouse movement or OK
shows the title bar, the menu (phone/desktop) and a small **Streams** pill at
bottom centre. The row opens only on a deliberate press: tapping or clicking the
pill, or Down on the Roku (opening it on hover, tried first on desktop, put a
big bar up by accident). It closes by tapping away from it (the page reports
taps as `pointer:down`), Back (the phone's gesture too, via `PopScope`), Esc on
desktop, or Up on the Roku; otherwise it goes when the title bar does (a
little longer while it's open). The menu button makes way for it. The title
bar and pill also come up over the loading, fallback and unavailable screens,
so another stream can be picked without waiting out a fallback. The pill
shows only while the row has something in it, and is checked again when the
site's lists arrive: on the Roku it used to stay up after its only recent game
turned out finished, and Down then opened nothing (NFL Network, 2026-10-28;
the phone and desktop already redrew it).

- **THIS GAME** (left): the match's other streams, the same HD/SD as what's
  playing first, best sources first; recently failed ones last, so they only
  show when there's room (user, 2026-10-08: "keep showing it unless there are
  better options"), with the failure in the quality's place.
  **RECENT** (right): other games played lately (`Recents`, one per game),
  kept while `/api/matches/live` lists them, or for 24/7 channels (no start
  time, never on the live list) while `/api/matches/all` does. The full list
  alone won't do: it keeps games for hours after they end (Browns-Steelers was
  still on it 12 h after kickoff, with no streams). On the Roku, Down lands on the first recent
  game, else the first of this game's streams (a start on the divider read as a
  stop you could never get back to).
- Cards are all one size with the same three slots (top row, name, details);
  details lead with quality ("720p60 · Admin 1"). The title bar's second line
  too: "1080p30 · 6.2 Mbps · Admin · Stream 1".
- The title bar (user's ideas, 2026-11-01) also carries the game's badges at
  its left, overlapped as on the recent cards (its poster in a disc without
  two teams), and how many are watching at its right, eye and count as in the
  lists. The count is asked for afresh when the game opens and every
  `viewersRefreshMs` (30 s) while it plays (`Backend.fetchViewers`, ppv: the
  event's own entry, ~2 KB, `/api/streams/<id>`), so it's never the number
  from when the stream started; a backend without counts shows none. The
  event's entry and the list don't agree exactly (7.6k vs 8.7k the same
  minute), the entry being the fresher.
- On the Roku, a reconnect after a restart that hadn't played yet keeps the
  darkened poster as it is; it used to dim it again under the spinner, then
  lighten it when the new link came, in one wait (user, 2026-11-01).
- Picking switches in place (the same player; `PlayerWebView.load` on
  phone/desktop, a fresh StreamTask on the Roku). Back still returns to the
  list, which then marks whichever of the game's streams played last.
- **Falling back:** a stream that fails for good (never starts, or the
  reconnects give up) hands over to the next one like it: HD for HD, SD for
  SD, best sources first, the same language (compared as the language itself:
  "English" matches "English - NBC"), never one already tried. The spinner
  says "Golf 1 (HD) stopped working / Trying Admin 1 (HD)…", then a short
  "Switched to Admin 1 (HD)" note takes the pill's place. When nothing like it
  is left, the other kind (an SD stream beats nothing when every HD one is down;
  user, 2026-09-30), and only then "unavailable". Recently failed streams come
  after every other: working ones of either kind first. "Unavailable" offers
  a retry of the same stream: the Retry button on phone/desktop, OK on the
  Roku ("Press OK to try again, or Back to pick another stream."; until
  2026-10-28 the Roku only offered Back). A source's server can come back
  minutes later: NFL Network's one server dropped, came back for three
  minutes, and dropped again.
- **Recently failed:** a stream that fails for good is remembered like its
  quality (`StreamFailures` / `failedNote()` in common.brs), through restarts,
  for `player.failedForMinutes` (an hour) or until it plays. Its quality line
  says "Failed 12 min ago" in a soft red (`palette.failed`, not the LIVE red),
  in the streams list and on the row's card. Relative, not "at 8:26 PM": the
  clock time didn't mean much (user, 2026-10-08). Until 1.0.109 a failure was
  forgotten when the player closed, so it came back as an untried stream.
  On the Roku the row card puts the note and the language on separate lines
  (a label has one colour).
- **Stream rows are one height:** room for the quality line whether or not a
  stream has one, the name centered when it's alone (the TV's fixed 92 px rows
  always did; `_StreamRow` grew a line taller once played until 2026-10-30).
- The numbers (cards per side, recents kept, the note's time) and the wording
  are in `shared/app_data.json` (`player`, `playerText`).

**The same game under two listings** (all apps, 2026-10-26). RECENT keeps a
game only while the site's live list has it, by id. The site can list one
game twice: MNF was watched as "Philadelphia Eagles vs Dallas Cowboys" (one
id) while the live list had "Dallas Cowboys vs Philadelphia Eagles" (another),
so the row dropped it as finished. Now a recent game also counts as on when
the live list has a game with the same two sides, in either order, "vs" or
"at" (`gameKey`).

### Buffer gaps

Some feeds leave holes in the buffer (seen: 1–4s and 9–18s buffered, nothing in
between). Playback stalls at the hole, and `hls.liveSyncPosition` can point back
into the stale stretch, so "jump to live" replayed the same few seconds forever.
The watchdog now hops to the next buffered range after ~1s of stalling, and
only trusts `liveSyncPosition` when it lies inside the buffer. This applies to
Android too.

The same loop came back another way (2026-09, on a 1080p60 source on Android):
playback stuck at one spot with data buffered past it. hls.js nudges the
playhead three times, then raises a fatal media error; `recoverMediaError()`
reloads from where it was, so the same segment played again, over and over. And
the watchdog's jump to live could land *behind* the stuck spot. Now:

- Jumps to live only ever go forward; if live isn't ahead, the watchdog steps
  1 s past the stuck spot instead.
- Stuck again within 15 s of that, or a second fatal media error within 30 s of
  a recovery: the app reloads the stream (a fresh link, at live) instead.
- Playing on but well behind live (`hls.latency` more than 12 s past its target,
  and under 120 s so a feed with bad timestamps can't set it off): jump to live.
  This covers a short network blip that hls.js rides out by itself, and the
  app's jump to live on coming back from the background, which uses the same
  code.
- The takeover logs what it does about trouble (`[player] ...` in `adb logcat`):
  hls.js errors, stuck spots, catching up, and segments that took longer to
  fetch than to play.

For the 20 s timer, progress means half a second of video or more over the
last 2 s (first, in 1.0.104, 0.2 s per half-second check, which also drove the
hops and restarts and fired them on mere stutter; see "Adaptive again"). hls.js
nudges the playhead 0.1 s at a time when stuck, and those used to count, so in a dead zone the watchdog never read the stream as stalled: the
picture sat frozen with no word for as long as the network was gone. Now after
20 s it tells the app, which shows "Waiting for connection…". And when the
stream plays on by itself after that (the network came back), the page tells
the app "playing" again: it used to say so only once, so the spinner stayed up
over the playing stream, sound and all, until the app's next look (up to 10 s).
Tested on the emulator with the network off for 70 s: the message came up, and
the spinner lifted ~4 s after the network returned, the same stream playing on.
The player page is also exactly the screen's height now (the video sat on a
line of text, 4 px taller, and the page could be scrolled by that).

### The weak note, and the player's log file (phone and desktop, 2026-10-28)

**"Weak connection"** stays up while the connection is the trouble (stuck
and `networkSuspect()`), and goes 10 s after playing steadily again, so a
connection that stutters on doesn't flash it off and on; "Reconnecting…"
takes its place (the spinner says so itself). It was a 4 s note at most once
a minute, missed on the first pass through a dead zone (2026-10-25).

**The player's log in a file** (`PlayerLog`, lib/src/player/player_log.dart):
what's played and everything the page logs, timestamped, ~1 MB then
`player.1.log`. The phone's system log rolled over within the hour (a replay
at 7:33 PM was gone by 8:45, 2026-10-25), and desktop had none. Android:
`adb shell cat /sdcard/Android/data/com.micahmo.sports/files/player.log`
(release builds too; from PowerShell, Git Bash mangles the path); Windows:
the app's support folder (`%APPDATA%`). Since 2026-11-04 each page line
names its stream (`[player] (NBC 2) …`: two desktop windows write to one
log), and each freeze for want of video logs how long it lasted (`froze 3.8
s`, from the video's waiting to playing; "(with a jump)" if it seeked
meanwhile), so freezes can be added up and compared with the TV's.

### Debugging

Launch with `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port=9223`
and `curl http://127.0.0.1:9223/json/list` gives a CDP target, like the Android
recipe below. `Runtime.queryObjects` on `Hls.prototype` finds every hls.js
instance in the page, including ones hidden in closures.

### Building

Flutter 3.35 can't build with Visual Studio 2026 (it asks CMake for the 2019
generator); 3.38+ can. If a build fails with "Does not match the generator used
previously", delete `build/windows`.

## Roku

A Roku can't run the embed page (no JS/WASM engine, no web view) and its TLS
stack is fixed, so it can't get or fetch the playlist itself — tested: 403 from
the device. What it *can* do, measured on an 85" Roku TV (OS 15.3):

- download a segment from TikTok's CDN in ~0.4–0.6 s and strip the fake header
  with `roByteArray.ReadFile(path, offset, length)` in ~25 ms;
- run its own HTTP server on a `roStreamSocket` and have its `Video` node play
  `http://127.0.0.1:<port>/…` from it;
- speak WebDriver (plain HTTP + JSON) with `roUrlTransfer`.

So the design is: a **Selenium standalone Chrome container** on the LAN
(`selenium/standalone-chrome`, template in micahmo/docker-templates) does the
browser part. The Roku app opens a WebDriver session, loads the embed page,
reads the playlist URL from `performance.getEntriesByType("resource")`, removes
the page's own player (`jwplayer().remove()`, or the server decodes and
downloads the whole stream for nothing), and from then on asks that page to
`fetch()` each playlist (~120 ms round trip). Its local proxy rewrites segment
URLs to itself, downloads them straight from TikTok, strips the header and
serves plain TS to the player. The video never passes through the server.

**Serve one rendition, never the master.** The page may hand over a master
playlist (1080p at 8 Mbps and 540p). Given the choice, Roku's player starts on
540p and stalls trying to switch up through the local proxy: one frame of
video, then paused/buffering cycles and black. The app picks the master's
highest-bandwidth rendition itself and serves only that media playlist. Which
one the page exposed first used to be a matter of timing, which is how this
showed up as a "regression".

A stream that isn't broadcasting still hands over a playlist URL, but the
playlist answers HTTP 200 with the body `Not found`. Check that a fetched
playlist starts with `#EXTM3U` before playing, and say the stream is
unavailable (as the phone app does) instead of letting the player fail with
"an unexpected problem".

Each stream's local server takes the first free port from 8888–8911: the
previous stream's server can still be finishing a request when the next
starts, and sharing a port hands the player the old stream.

Sessions: Home kills a Roku app outright (`EXIT_USER_NAV`) with no chance to
clean up, so the app remembers its session id in the registry and deletes it on
the next launch, and Selenium's idle session timeout reaps anything else.
Selenium also needs `browserName: chrome` in the capabilities to route a session.
Sessions ask for `pageLoadStrategy: "none"`, so loading the embed page doesn't
wait for it to finish. ppv.st's pages, with their ad scripts, sometimes kept
loading for minutes, and every command queued behind the load: the spinner ran
86 s and 135 s (2026-10-28) where `findPlaylist` meant to give up after 20 s.
Nothing needs the load: `findPlaylist` polls for the playlist request either way.
A page that never arrives at all (its host down, 2026-11-01 16:02) is different:
navigating returns at once, but every look for the playlist then waits out the
session's 10 s script limit, and `findPlaylist` made 40 looks, so the spinner
held 3.5 min before falling back (staged 2026-11-04 with an unreachable
address). It now stops by the clock, 25 s from the start (about what the 40
looks took on a page that answers), and logs "no playlist from the page after
N ms". Staged again: 32 s (three looks), then on to the game's next stream; a
normal page still played in 6 s.

Background refresh: every minute the screen on top reloads quietly, but only
after 10 s without input. `roDeviceInfo.TimeSinceLastKeypress()` counts only
the physical remote; keys from the Roku mobile app (ECP) don't reset it, so the
screens also record input themselves (`noteInput`) and the timer goes by the
more recent of the two.

Stream quality (resolution, frame rate, bitrate) is measured by the proxy:
bitrate from segment sizes over their `#EXTINF` lengths, resolution and frame
rate from the H.264 SPS and PES timestamps at the start of a segment
(`source/tsinfo.brs`), since the Video node reports height 0 and no frame rate.
Two things to keep:
- Read only the start of a segment. Walking a whole 6 MB segment in BrightScript
  blocks the proxy's thread long enough for the player to run dry.
- Don't touch the Video's content during playback, not even `content.title`:
  doing so made the next segment take ~11 s and the stream stall, every time.
  That's why the quality isn't shown in the player's own title bar.

Reconnects overlap: the old stream task can still be stuck in a slow fetch when
the new one starts. So a task closes only its own browser session (never "the
remembered one", except the first stream of an app run tidying up after a
crash), a failed new link keeps the old one, and `quitRequested()` reads
the `quit` field instead of draining the message port, which also carries the
stream server's socket events. Getting any of these wrong crashed the app on
2026-09-24 whenever a reconnect met a slow fetch. (With the debug console
attached, a crash freezes the app in the debugger rather than exiting it.)

**Sessions that won't close (2026-11-01, SNF).** The server (Selenium,
`maxSessions` 4) runs one command at a time per session, and a page script
runs up to 30 s by default. When ppv's servers stopped answering, every
playlist fetch in the page hung, the TV's close (5 s) queued behind them and
was given up, and the session stayed open: the link that died, two
background new links on servers that didn't answer, and the reconnect's
first try. With all four slots taken the reconnect sat on "Starting a
browser on the server..." for two minutes (the server's log showed no close
from the TV at all; closed by hand, a browser came at once). Now each
session caps page scripts at 10 s (`/timeouts`), so nothing holds a session
past that, and a close that doesn't go through is kept in the registry and
done again before the next session opens (`closeLater`, `closeLeftOpen`).
Checked on the server: a close sent behind a script that never answers went
through 9 s later, when the 10 s cap ended the script.

Source reliability differs: on 2026-09-24, admin's 720p segments (TikTok's CDN)
had 2 of 1,794 downloads over 5 s; foxtrot/hotel's 1080p segments (the site's
own servers) had 12 of 891, each ~11 s against 6 s segments, enough to stall.

So the proxy downloads segments in the background: the newest few as soon as a
playlist lists them, and a second copy of any download still running after 4 s,
serving whichever copy finishes first (those slow downloads look like a request
stuck on the server). Tested by pointing every 4th segment's first copy at an
unreachable address: each cost ~4.4 s instead of stalling, and playback never
buffered. Prefetch alone gains little, because the player asks for a segment
almost as soon as the playlist lists it; hiding the newest segment from the
player would buy a whole segment of cushion, at ~6 s more delay behind live.

A download that fails outright is tried again after 0.5, 1, 2 and 4 s, with
the CDN's error code logged. The tries used to go straight after one another,
and on 2026-10-04 four admin segments failed all three within a tenth of a
second (other segments loading fine meanwhile, so most likely not yet on the
CDN just after being listed); the player skipped the one it needed and froze.
Spaced out, the tries span ~7.5 s, within the ~12 s the player has in hand.

Things that were tried and didn't pan out: headers/HTTP-2 tricks for the
playlist (it's the TLS fingerprint), and a server relay that re-serves the video
(works, but unnecessary once the Roku can unwrap segments itself).

### The picture under the spinner (tried on the TV, dropped 2026-10-22)

The idea: the spinner over the picture the player stopped on, dimmed (as
under the title bar), not over black. The user liked the look, but the Roku
blanks its picture while buffering, so a stall went black first and the
picture came back dimmed only for the hold that follows: "the black screen to
overlay transition, that's worse than no dimmed picture at all". A restart or
reconnect blanks it too (stopping the player clears it, apps can't capture a
video frame, and most Rokus decode one video at a time), and the player
ignored a seek past a lost segment while buffering, which would have kept it.
What could work, untried: pausing the player ourselves just before it runs
dry (the proxy knows what it handed over, the player how far it played), at
the risk of extra spinners when the estimate is off. Phone and desktop keep
the last frame while buffering, so they could do it simply. (Built that way
on 2026-10-28: next section.)

### Pausing before it runs dry, and never black (TV, 2026-10-28)

**Pause before dry** (`onDryCheck`, every half second): the video the player
has in hand past the picture is what StreamTask handed it since this player
started (`servedSecs` less `served0`, taken at each new content) less its
position. A steady ppv.st stream keeps 10-20 s (measured 2026-10-28). Under
`tvDryPauseMs` (1 s, shared/app_data.json) while playing, the TV pauses
itself: the picture stays, dimmed (`dryDim`), our spinner over it, and the
stall timer runs as if buffering. On again once it had 2 s plus
the next ramp step (4, then 6) in hand, so that pause is the hold, with the
picture up, and banks the cushion as rampUp did. Tested on a staged 50 s
playlist freeze, then a real one (ppv.st segment 404s, 19 s): frozen picture
and spinner, then straight back to live. If it runs dry anyway (Roku
buffering), the old path (rampUp, a hold) is as before.

**The margin, measured** (2026-11-13): was 2 s, a guess. Four staged
playlist freezes on NFL Network: each time the Roku went into buffering with
the count at 0.41-0.43 s, about 0.4 s of play after the last check, so it
plays to within ~0.05 s of what it has and the count is accurate. With
checks every 0.5 s, 1 s pauses it with 0.5-1 s still in hand, never dry, and
spends a second less of the cushion each time.

**The cushion** (2026-11-01, `tvCushionSecs`, 12 s): on again only with
`tvCushionSecs` in hand (or the old target, if more). ppv's RedZone paused
about every couple of minutes: refilled to 6-8 s, the next stall in the source
drained it again. Measured over 25 minutes of the TV's log, the source keeps
real time (40 three-second segments every 2 minutes) but stalls and bursts:
the stalls it caught up from went at most 9 s deep, nearly all 7 s or less, so
12 s rides out every one, and stays under the ~13 s the player was seen to hold
at that bitrate (its buffer fills by size, so 15 s might never come). It only
drops for good (~8 s) at a new link or a restart, so that pause still happens,
refilling to 12. Paused this way it's near live (nothing left to hand over),
so the cushion is how far behind it plays and doesn't add up the way holds
bank. While it's coming in, the stall timer starts over (a source that takes
over 20 s to refill isn't a stalled player); with at least the old target,
nothing more for 5 s, and segments downloaded that the player hasn't asked for
(`readySecs`: it asks for each as soon as it's listed while it has room, so a
buffer full short of 12, as a higher-bitrate stream may be), on anyway. The
first build went on after 5 s of nothing without that check: the source had
stalled, it went on at 7 s, and it froze again (14:00:27).

**Filled at the start too** (`fillFirst`): a start (new stream, reconnect,
restart) played with ~9 s in hand, and with the cushion in, most pauses came
10-45 s into one: six in 40 minutes (14:00:21 to 14:38:20), each well under a
minute after a start, while once refilled it went many minutes without. So at
its first "playing" it pauses again under the poster and spinner the start
already has, muted, until it has `tvCushionSecs` in hand (or 8 s with its
buffer full), as the pause before running dry does: usually ~3 s more, not a
set wait (12 s at every start, 1.0.135, was "painfully slow"). The user: "the
beginning is the best time to build up time since the user expects a spinner
there anyway". Not before a hold (it fills its own way); after a restart's
seek past what it had shown, over the dimmed picture.

**And deeper at the start** (`tvStartFillSecs`, 22 s): the user, once this
was in: "i don't care how long the initial spinner is ... i'd much rather
have no spinners once live", and "only raise if it helps". Past the ~13 s the
player holds (its buffer fills by size), what StreamTask has downloaded for it
and it hasn't taken counts too (`readySecs`): a stall uses that up before the
player's own. 22 because the pauses after a refill were holes in the source
(12 s at 14:14:40, 18 s at 14:18:40, 12 s at 14:22:44), which a cushion has to
outlast, and a hole of 20 s or more restarts at live (`onJumped`) and throws
the cushion away regardless: 20 plus the 2 s pause line, and no more.
Mid-game refills stay at `tvCushionSecs`. If nothing more comes for 6 s
(the paused player not asking for its playlist, say), on with 12 or more.
Seen working 14:57:46: 9 s in hand, on 6.7 s later with 17 in hand and 6
more in StreamTask. While it fills, how far along shows inside the spinner
(`tvFillPercent`, "64%"; on trial, the user: "if we don't like it, we zap
it"; kept: "helps the user be more patient during the longer initial
load"): what it has over `tvStartFillSecs`, from the first video it's handed
while the player buffers (counted only from its first "playing", after the
player's own ~9-12 s, it came up late and at 40-55%). It glides to
each new figure (`onPctTick`, every 0.1 s): video comes in 3 s pieces, and the
first try jumped ~14% at a time ("it showed like 3 different numbers"). And it
runs to 100, up a tenth of a second, before the picture starts, also when it
goes on short of the fill (the first try stopped at 95). Only this part of a
start can say; finding the stream and its link can't tell how long they'll
take. Muted from before a start first plays (`muteForFill`): it sounded for
the moment before the fill paused it ("a blip of audio", 15:04:16).
`servedSecs` counts a segment only when it goes to the player now running:
after a restart, segments the old player had asked for finish and are dropped
(`pumpAll`), and counting them read 4-8 s too much in hand, so the TV ran dry
(black) 10-15 s after restarts instead of pausing (TNF, 2026-10-29: 4 s extra
at 22:18:44, 8 s at 21:19:53, seen with a temporary in-hand log line).
And a segment counts only once every earlier one this player asked for has
come too (`countServed`, by each segment's place in the list), and once per
player. The Roku asks for several at once; one slow to come left it dry while
the later ones, already counted, read as ~8 s in hand (21:54:09, a segment
slow 4 s; 22:27:28, the earliest of three took 3.2 s). A segment that fails
for good stops being waited on.

**Reconnects keep the picture**: the old player is paused, dimmed, under
"Reconnecting..." (nothing it does counts meanwhile: `keptPicture`), and is
stopped only when the new link is ready (`onStreamUrl`). The Roku can't keep
one picture while loading another, so ~2 s of the poster follow. No hold
after a reconnect any more: it showed the new link's first picture dimmed and
paused, one more change on screen (the user: "dimmed or undimmed a couple
times"); the next pause before dry banks the first step instead.

**The poster instead of black** (all apps): starting, loading a new link, or
buffering, the game's biggest picture, darkened (to 40%, the dim's level),
under the spinner (`backdrop` on the TV, `_Backdrop` on phone and desktop,
fitted where the video goes, fetched ahead when the streams page opens).
`Backend.backdropUrl`: the adapter's `backdrop` (ppv.st's poster without
"-thumbnail": 1280x720 rather than 300x168), else the poster. Black for a
game with neither. Not over a kept picture: the real frozen frame first.
Every copy of a match carries `backdrop` along: `withViewers` (the phone and
desktop lists' counts) and the TV's saved recents dropped it, so the biggest
games and anything reopened from recents showed the thumbnail stretched
(2026-10-30, Bulls-Celtics on desktop).
On the TV it stays through a hold that follows running dry, until the
"playing" after it: the player had drawn no new frame before the hold paused
it, so taking it down at the first "playing" left the dimmed picture black for
the hold (2026-10-29). And from the moment a restart at live stops the old
player (`restartAtLive`): until the new one buffered, nothing covered it, a
moment of black (2026-10-29 22:39:01). And before it: a restart, or a
reconnect's new link over the kept picture, puts the poster up and stops the
player 0.2 s later behind it (`startOver`, `onSwap`). Stopped first, the
player's picture went black at once and the poster came a moment later, a
flash of black, though the poster was already loaded (2026-11-01 14:25:53,
logged: "poster up (ready)" 1 ms after "stopped"). The restart's short list
(`trim`) is asked for only once the old player has stopped, so a playlist it
fetches in that 0.2 s doesn't take it; the spinner goes up with the poster (a restart from a pause before running dry had taken it down, and it was gone 0.7 s until the new player buffered, 14:35:48). Tested 14:35:48: no black.

**Holds**: muted from when one's due until the picture's uncovered (a blip of
sound got out before the pause, 2026-10-26); the cover stays until the
player says "playing" after the hold, past any replay skip (it came down on a
rewound picture for an instant); dimmed rather than black unless a replay may
be skipped. A new link found while the player spins restarts the 20 s stall
timer (`newLink`), which had thrown away a link found a second earlier
(2026-10-25 14:32). Paused before running dry counts as spinning too: there
the timer reconnected 4 s after a new link had the video coming again, a 6 s
restart for nothing (TNF, 2026-10-29).

### Frozen while "playing" (TV, 1.0.140)

On 2026-10-25 (21:47) the source's playlist stood still, the picture stopped,
and the Roku's player never said "buffering" (ECP reported it, the Video
node's state stayed "playing"), so the stall reconnect, which starts on
buffering, never came: it sat frozen until the stream was picked again, which
played at once on a fresh link. Now a once-a-second check (`onStill`)
reconnects when the position hasn't moved in 10 s while the player says it's
playing (not during our holds; the short holds over a hole are ~2 s).

Shorter freezes the player calls playing get the dim and spinner of a pause
before running dry once they've lasted `freezeSpinnerMs` (1 s; whole seconds
by this check). On 2026-11-26 (13:11:51) the TV paused 2.5 s with the
spinner while ppv's slow playlist slid past a segment, played on, and half a
second later reached the hole the segment left: the Roku held the frame
while "playing", no spinner, and the user saw a freeze right after the
spinner went (a second one 20 s later, the next missed segment). The spinner
shortens nothing; it says it's a freeze. It comes down when the picture
moves, or is left to whatever the player goes to next (buffering, our pause,
a reconnect).

On the TV the check runs every 0.1 s, off the position's own steps: the Roku
player moves `position` every 0.5 s whatever `notificationInterval` says (0.1
was accepted and ignored; measured 2026-12-12, 10-11 steps per 5 s, the
longest gap ~540 ms). So the spinner goes up once the position has stood
`tvFreezeSpinnerMs` (750 ms); 400 ms caught the normal steps and flashed the
dim twice a second. Within 5 s of one coming down it needs 2 s, so the
screen can't toggle quickly. It comes down at the first step after. Coming
out of our own pause the spinner comes down as the player is told to play,
not at the first step: held until then (2026-12-11..13) it stayed half a
second or more over moving video. Paused before running dry, if the player
runs out anyway, plays a moment and pauses again, the pause's dim and
spinner go back up (its "playing" had taken them down, and on 2026-12-13
16:40 the picture sat frozen 47 s with nothing over it).

### Emoji in titles (TV)

The TV's fonts have no emoji, and a Label has one font with no fallback, so
each emoji drew as a box: "🏈 🏈 🏈 NFL RedZone 🏈 🏈 🏈" (the site's title,
2026-10-25) showed as three boxes each side. The TV drops emoji from match
titles as it reads the lists (`cleanTitles`, `noEmoji` in common.brs), with
the spaces they leave; phone and desktop show them. (Drawing common ones as
small images, e.g. our football icon for 🏈, would be the nicer version if
emoji titles become common.)

### Servers that drop a stream

The `lb*.strmd.st` sources (delta, foxtrot, hotel) can lose a stream on one
server while others carry on: on 2026-09-25 delta's playlist on whichever
server we had started answering 404 every 30 s to 6 min, and a new link often
came back already dead. What we measured with a browser session:
- Each fresh session gets a new token, often on another server (lb5, lb8, lb11,
  lb16...). The token isn't tied to the session.
- Reloading the page in the same session gets a new token but usually the same
  server, cookies and storage or not (there are none). That's why the old
  in-session refresh kept handing back the dead link.
- Every server lists the same segments at the same media sequence, so the
  player can switch links mid-stream without a gap.
- The page gets its link from `embed.st/fetch`, decoded by the WASM lock, so a
  new link means loading the page; we can't call that ourselves.

So on the Roku, when the playlist stops answering, `MintTask` opens fresh
sessions in the background (up to three, as the first link may be dead too)
while the proxy keeps giving the player the last good playlist; the player
plays on through its buffer and carries on from the new link. The full
reconnect stays as the backstop. At start, a link that doesn't answer gets two
more fresh sessions before the stream is called unavailable.

A server can also struggle without dropping the stream. ppv hands each fresh
link one of several servers (netanyahu, vishnu, bharat), and at RedZone's
kickoff on 2026-11-01 the TV's link sat on the busiest one for 20 minutes:
playlists ~1 s with 6-8 s spikes, the picture's clock skipping 6-9 s about
once a minute, dry pauses, restarts at live and one full reconnect. Over the
same minute a fresh link on bharat answered in ~0.2 s and skipped nothing. So
on the Roku, 3 signs of trouble within a minute (a playlist slow enough that
the player gets the last one, or a clock jump) also start `MintTask`, and its
link is used only if it's on another server that hasn't struggled in the last
5 minutes; at most every 2 minutes, sooner after a link it turned down
(`tvRoam*` in shared/app_data.json). Sooner only once in a row, though: on
2026-11-04 (Celtics, 21:38-21:51) all three servers struggled, and it looked
every 25-40 s for 20 minutes, offered a struggling server each time
("keeping this one"), each look a browser session on the stream server. Now
the first turned down may look again at the next signs of trouble (last
night's third look found bharat), and each more in a row waits 30 s longer
(`tvRoamRetryStepMs`), up to the 2 minutes; a switch starts the count over.

**When the playlist stops answering (2026-11-04).** The new link is looked
for at the first playlist fetch with no reply, alongside the retry, not once
the retry has failed too: that waited ~8 s more, and the TV ran dry 1-5 s
before the new link came (2026-11-01 20:27 and 20:36, 2026-11-02 23:20). If
the retry answers after all, the new link is treated as a roam (used only on
another server). If the link is dead, the new one is taken, unless it's on a
server that has struggled in the last 5 minutes (the dead one counts): then
once more, and the second is taken whatever its server. On 2026-11-01 20:46
a dead link's new one landed on vishnu, which had struggled all night and
didn't answer either: ~20 s of an 85 s spinner. The log names each link's server. Tested on RedZone: 13:01-13:25
without it, five freezes (one 11.5 s), a restart and a 30 s reconnect; then
four switches in 10 minutes, none noticed, and no pauses. With 4 signs it
went looking only as a 7 s freeze began, and once landed back on the worst
server, hence 3 and the 5 minutes.

`MintTask` itself also passes over a link on the server being left (its
`avoid`), before fetching anything from it (ppv's master playlist sits on the
same server as its rendition), and opens another session; the third session
takes any server. Checking such a link waited out two 8 s fetches: on
2026-11-07 19:37 the first new link was on the dead server, and that check
was 16 s of the spinner while another server was fine. The trade: when every
server stalls at once (most of that evening's outages) and the one being left
recovers first, passing it over can cost ~5 s; seen firing three times that
night, it made switches neither faster nor slower on average. Kept for the
single-server deaths, where it saves most of a spinner.

**Segments crawling** (2026-11-30). ppv's segments come from a CDN by signed
URLs, and once (MNF, 20:52:58) every one crawled: each needed a second copy
(slow past `stuckDownloadMs`), the copies were as slow, one took 26 s. The TV
paused at 20:53:13; one segment arriving at 20:53:21 started the stall's 20 s
again, and the reconnect at 20:53:41 got a new link on the *same* server whose
segments came in 2.6 s: 47 s of spinner, cured by nothing but fresh URLs. So
`tvCrawlSegments` (3) slow ones within `tvCrawlWindowMs` (20 s) find a new
link in the background (`noteCrawl`), on any server (no `avoid`: the server
wasn't the problem), and switch to it as a dead link does, the player playing
on. That night it would have started at 20:53:11 with ~2 s still in hand.
Three in 20 s turned up in the kept logs only then and in the 11-21 CDN outage
(where new links didn't help, so at most every `tvRoamEveryMs`), never on a
healthy stream, though single slow segments are common (23 on 11-08).
Phone/desktop: not built (no stream server, see below).

**A playlist that answers but stops moving** (TV, 2026-12-12). ppv's
playlist sometimes answers every 2 s in ~0.1 s with nothing new for 25 s
(2026-12-06 13:43), and a fresh session had segments at once; only the
stall's 20 s found that. Now `tvListStillMs` (12 s) of answered playlists
with no new segment finds a new link in the background as a crawl does
(`noteListMoving`), not on a link younger than `tvCrawlFreshLinkMs`, at
most every `tvRoamEveryMs`. Seen 2026-12-13 17:22:50: switched in 3.9 s,
no pause.

Installed that evening, it switched at 22:45:39 and the game played on. At
22:48 the CDN crawled for every link on every server: the new link was as
slow, and each reconnect's StreamTask found yet another link 5 s in, which
only started the stall's 20 s again; three reconnects, ~3 min, then SD. The
back watch then offered HD (its playlist answered), the user took it, and HD
spun 3.5 min more through three reconnects back to SD. Three changes:
- On a link younger than `tvCrawlFreshLinkMs` (30 s: a start, a reconnect,
  a switch for crawling) no new link is looked for. Crawling there is the
  video's servers: 3 slow within 20 s spanning `tvCrawlSpreadMs` (5 s, so
  not one burst of a start's parallel requests) set `cdnCrawl`, and on the
  stream picked, with another to fall back to, PlayerScreen falls back at
  once (`onCdnCrawl`, as `onRepeating` does). Fallen back already, or with
  nothing else, it reconnects as before (no back and forth).
- The back watch's look (`MintTask` probe) also times the newest segment
  (`segmentKeepsUp`) and counts only if it comes faster than it plays;
  untimable (refused, no playlist) doesn't count against it.
- Staged on the TV (hooks, removed): a faked crawl at 10/13/16 s fell back
  from HD 16 s into its link and SD played 7 s later; the same on SD left it
  alone. The looks: one forced slow (50 ms limit) said false, then two real
  ones timed a 5 s segment in 0.8-0.9 s and offered HD.

Not on the phone or desktop yet (parked, 2026-09-25): they'd load the page in
a hidden same-site iframe inside the player page (tested: its link can be read,
~1 s) and switch hls.js over with a playlist loader that swaps the dead URL for
the new one. The iframe tended to land on the same server as the page, so it
would need retries too.

### The stream picked, back (TV)

On 2026-11-01 RedZone's HD feed died for ~10 minutes (15:26-15:38; its page
gave no playlist), the TV fell back to the 540p copy, and the user kept
switching back by hand to see whether HD had returned. Now, fallen back from
the stream picked, the TV looks for it in the background every
`tvBackCheckMs` (60 s): `MintTask` with `probe` opens a browser session on its
page, as when finding a new link, and closes it once a working playlist turns
up. After `tvBackChecks` (2) in a row it's offered: "NFL RedZone (HD) is back
· OK to switch", alone where the pill goes, and it stays up (other notes
come and go over it) until the user brings up the title bar (any button but
OK) and leaves it; from then on it comes and goes with the bar, until the
next fallback. OK while it shows switches back, as
picking it from the row would; the stream's "Failed … ago" is cleared.
It's still looked for while offered, and one failed look takes the offer
back (its note too, if up) until it works twice in a row again.

- **Offered, not switched to:** switching is a fresh start (poster, fill,
  spinner), and the user would rather pick the moment than get a spinner
  mid-play (see the start fill under the cushion). Two in a row because ppv's
  page can hand out a playlist that dies a minute later.
- **Switched to, after a shared outage** (2026-11-21, Celtics-Kings). ppv's
  video host sent nothing for 4.5 minutes (22:51:46-22:56:13), every link on
  every server, playlists answering throughout. The TV gave up on Away (HD)
  after three reconnects and fell back to NBA TV (HD), which stalled the same
  way, then played on when the video came back, there by chance. Away was
  offered back at 22:58:28 and the note went by unseen; from 23:00:24 NBA TV
  sent the same two segments over and over, pausing, then ran dry. User: if
  everything failed at once and came back at once, it should stay on the one
  picked. Now, when the stream fallen back to stalls too (onStall), the
  outage was theirs together, and the one picked is switched back to by
  itself once it works `tvBackChecks` times in a row, not offered: that
  night, at 22:58:28. Staged 2026-11-25: a fallback silent 60 s stalled,
  and the next look at the one picked switched back. Missing segments (404)
  and a 30 s silence don't count: the TV skips the first and rides out the
  second on its cushion, playing on, so they're not an outage to share.
- **One check at a time,** on the same Chrome server as playback; a check takes
  the 7-20 s a link does and holds one session meanwhile.
- **TV only, for now.** Phone and desktop have no stream server: the page
  must run to hand out its playlist, and a hidden iframe beside the player
  (see "Servers that drop a stream") would be the way. Their quality-up offer
  ("canup", the up pill) also sits where this would, and the two would need
  to be one offer. A known difference, in the parity table, to close some day.

### A source repeating itself (TV)

On 2026-11-21 from 23:00:24 NBA TV (HD) sent the same two segments, byte for
byte (4614273 and 4812801 bytes), as new segments under new addresses, a pair
every ~13 s: 8 s of video that wasn't new, in 13. The player played none of
it, but the in-hand count did: it paused twice, then, with a few tiny
segments (881 KB, 84 KB) after, ran dry unpaused at "13.6 s in hand by the
count" and blanked to the poster.

Now a new segment whose picture's clock matches one already sent on the same
link (`checkClock`, which already skipped segments downloaded twice) is a
repeat (`noteRepeat`): not counted in `servedSecs` or `readySecs`, and a sign
of trouble for roaming, since a struggling server might be the cause.
`tvRepeats` (6) within `tvRepeatWindowMs` (90 s), about 40 s of that night's
pattern, and the stream itself is given up (`onRepeating`): back to the
stream picked if it had fallen back from it, else on to a fallback, as when
reconnecting gives up. A new link lists the same recent video at other
addresses, so the first match against a stamp from before it takes the stamp
over instead of counting: the repeats' own signs of trouble bring a new link
after three, and staged on the TV (2026-11-25) every repeat after it matched
an old stamp, so the count stopped at three. Staged with that fixed, six
repeats gave the stream up 18 s after the first. On 2026-12-12 (18:24)
Army-Navy HD looped 4-5 segments every ~30 s, the same bytes under new
picture stamps, even on a fresh link, so the stamp match missed it; a
segment is now also a repeat when its size and three 32-byte samples (at
30/50/70% of it) match one already sent on the link (`sameVideo`). Seen live
2026-12-13 16:40: six in 90 s on RedZone HD, which fell back to SD. TV only: phone and desktop
play through hls.js in the page, which would need its own check.

### A game that has ended (all apps)

On 2026-11-24 the TV spun through reconnects and fallbacks for a game that
was over: ppv had dropped it from its list ~3 h after its start, and every
server answered 404. Nothing would ever play again, and the app kept trying
as for an outage.

Now, when a stream stops (the TV's reconnect or failedForGood; phone and
desktop's heal round or failedForGood) and the game started at least
`endedAfterMinutes` (120) ago, the app asks the site's lists first. All of
them answering and the game in none means it's over:
"This game has ended." over the poster, with Retry (OK on the TV), and
nothing more tried by itself: no reconnects, fallbacks or retry round.
Retry tries the same stream once more, in case the site dropped it early.

- **Both conditions,** not either: a game past its slot can still be
  playing (overtime, a late start), and the list can miss a game for a
  moment; a list that didn't fully answer (an error, a timeout) proves
  nothing, so it carries on as before.
- **Phone and desktop stop the page's player too** (`window.__appPlayer.stop`):
  hls.js destroyed, the video emptied, the page's loop and its play-on after
  a system pause halted. Without it, hls.js kept retrying under the message
  and the play-on un-paused it (emulator, 2026-11-24). A new page (Retry, or
  another stream) builds a new player.
- **Staged 2026-11-25** on the TV: the stream silent past the cushion and the
  stall, a reconnect starting, the check answering "gone", and "This game has
  ended." up within 0.4 s, the reconnect's browser session closed. Phone:
  the emulator, 2026-11-24.

### Short playlists and high bitrates

Some sources list only their last 4 segments (12 s). On 2026-10-04 an admin
stream at 12.5 Mbps froze the Roku's picture for ~4 s once a minute, like
clockwork, with no spinner: the player's position jumped ~4 s ahead and then
held. The segments were fine (continuous timestamps, fast downloads) and the
player was ~24 s behind live with its buffer ~94% full. Of 60 segments
published in 3 minutes it asked for 56: its buffer fills by size before it
holds enough seconds, so it asks for its next segment late, finds it gone from
the list and skips. (At 7 Mbps the night before, no skips.)

The proxy now offers the player the last 45 s of segments (`longerWindow` in
StreamTask): the source's CDN still serves a segment minutes after it leaves
the list (checked 5 min later). It passes through playlists with
an end (and, until 2026-12-30, with discontinuities: see "A break the source
marks"). The player gets the proxy's own numbering, one after
another: at first the list started over whenever the source's numbering
jumped, and a slow playlist answer could skip a number, so the list emptied to
the source's 4, the player (~20 s behind) fell off it and skipped, then again a
minute later (twice on 2026-10-04, ~20 s after a slow answer each time; the
source's timestamps were continuous). Now a jump only costs the segments
actually missed (logged as "missed N segment(s)"), and the list starts over
only if the numbering restarts (by 100 or more).
No freezes after. Phone and desktop don't need it: hls.js limits its buffer by
time (30 s) before size (60 MB), so it fetches each segment as soon as it's
listed.

The same window gives a flaky stream a cushion, with no delay for healthy
ones. After a hang the player carries on from where it paused, behind live by
the hang, and the segments it hasn't played stay listed, so the next hang of
that length plays through. (The same source that day also had 17 s playlist
hangs that hit a fresh link too, so getting a new link sooner wouldn't help.)
A reconnect (a stall past 20 s) would start at the live edge and lose the
cushion, so after one the player pauses the new stream for 12 s behind a black
cover and the spinner (`holdBack` in PlayerScreen) while the source publishes
on, then resumes 12 s further behind live with those segments in hand
(tested: resumed ~24 s behind, every segment ready before it was asked for).

**A cushion that ramps up** (1.0.137). At the edge with nothing banked,
every TV spinner reported 2026-10-08 to -19 (ten of them) came from the source
standing still 13-20 s or one slow segment, and the stream was steady once a
reconnect's hold had put it behind. 1.0.135 held every new stream 12 s before
it played, which cost every start that long, steady stream or not ("painfully
slow"). Now (the user's idea) nothing at the start, and each time the player
runs dry mid-game it holds a little once the picture is back (`rampUp`): 4 s,
then 6 s each, up to 30 s banked. A steady stream never waits; a flaky one
banks only what it needs to stop stalling. A replay is moved past first (see
below), then the hold: holding first left the rewound picture up for it. A
reconnect counts as one more stall
(a fixed 12 s until 1.0.138). Each hold is 6 s at most (12 s turned a 0.3 s
stall into a 12 s spinner; the user would rather have short ones), the steps
start at 4 s again after a restart or reconnect, and the bank never goes past
30 s; a restart or reconnect puts the player at the edge, so what
was banked is gone and only the hold that follows counts (1.0.139: holding all
that was banked, past the cap, held 40 s after a reconnect, 2026-10-23). A
new stream starts at none. Our own seeks (past a replay, past what a restart
had already shown) don't count as running dry: the skip after a jump's restart
once set off a 10 s hold (1.0.139). A restart in the middle of a hold ends it: its black
cover stayed up over the restarted player, sound and no picture, for the rest
of the hold (1.0.139). And the replay check waits out a hold: a second after
the picture came back the player was paused for one, the check gave up, and
a 14 s rewind replayed once the hold ended (1.0.139). A restart at live (below) starts
at the edge: by then the stall has spent the cushion anyway. Phone and desktop
keep a longer list of their own (see "A cushion in seconds" under Playlists and
segment downloads).

None of that helped while the proxy fetched the playlist and waited: a 17 s
playlist request held up the whole proxy, so the player couldn't get even the
segments it had in hand, and spun after ~15 s however far behind live it was.
The playlist is now fetched in the background like the segments (`askPlaylist`
in StreamTask): the player gets the source's newest if it comes within 1.5 s
(it takes ~100 ms), else the last good one, and segments keep flowing. Tested
with a build that held one playlist fetch in ten for 9 s: segments were served
all through each hold, no buffering. Phone and desktop already fetch playlists
in the background (hls.js).

### Segments only the page may fetch (1.0.123)

Some sources tie each segment link to whoever fetched the playlist. Golf began
doing it around 2026-10-15: the page in the server's Chrome fetches the
playlist, so its segment links worked for that page and were refused (403) to
the TV, which marked every golf stream failed and fell back. Checked from a PC
on the same public IP: refused whatever the headers, even connecting as Chrome
does (curl_cffi), even fetched before the page; but a playlist fetched there,
connecting as Chrome, gave segment links that played. Not the address, not
single-use links: the playlist's fetcher.

So when a segment fetched directly is refused, the TV fetches that one and the
rest of the stream's through the page (`viaPage`, `addTransfer` and
`pageSegment` in StreamTask, `segmentScript` in streamlink): the page fetches
the segment and hands it over as base64 through WebDriver, and the TV writes
it to a file and serves it as any other. It's triggered by the refusal, not by
the source's name, so any source that starts doing this is covered and the
others never pay for it. Measured: a 2.5 MB, 5 s segment arrives in ~0.5–1 s
to a PC and ~1.1–1.6 s on the TV (720p60 golf, 2026-10-16: playing 10.5 s
after starting, a few seconds slower as the first segments queue). No second
copy of a slow segment this way: the page's Chrome runs one script at a time,
so it would only queue behind the first. The video goes through the server
(fine on the LAN); phone and desktop don't need any of this, their web view
fetches both.

**Not for good** (1.0.127). A dying link refuses its segments too: on an admin
stream (2026-10-18) the link went (playlist 500), its next segment was refused
(403), and the TV went through the page for the rest of the stream, where
none of admin's segments came (its CDN, from the page: errors, or a page that
wasn't a segment), even after a working link arrived 4 s later. Every segment
failed for 25 s until the stall reconnected. So a new link starts direct
again, and a segment that doesn't come through the page either is fetched
directly at once, with the TV back to direct for the rest (that segment isn't
sent to the page again, so the two can't ping-pong). Golf pays one refused
request per new link.

**Gone, not late** (1.0.137). On 2026-10-21 admin's CDN refused a segment
every few, both directly and through the page, and the TV tried each again for
8 s (0.5, 1, 2 and 4 s apart, meant for segments listed before the CDN has
them), holding the player at it: a spinner each time, then a 20 s stall and a
reconnect. Refused both ways, a segment now gets two quick tries (1.5 s).
With video in hand the player plays over the gap (seen at midnight). One that
runs dry at it doesn't: it took the segments after it without playing until
`onStuck` restarted it 15 s on. So when a segment is lost for good (`lost`,
counted by StreamTask) and the player runs dry within 40 s of it, it starts
again at live 2 s into the spinner (`onLost`). Seen: restarted ~4 s into the
spinner, playing 5 s later. (Tried first: seeking past the gap, to keep the
picture up where a restart blanks it. The player ignored the seek while
buffering, its position unchanged, and the restart came 2 s later anyway.) And a stream is no longer given up as refused
(two refusals before anything played) once any of its segments has come: two
refused at the start marked admin's NFL Network failed and fell back to its SD
stream, which then played.

### Stuck after the source skips ahead (1.0.122)

After the source stalls it sometimes comes back having skipped part of the
game, its segment numbering unbroken but the picture's own clock (the
segments' timestamps) 6 to 32 s further on, sometimes with a few segments
missed too. A player still playing goes straight over the jump. One that ran
dry in the stall doesn't: it takes segment after segment (18–21 s of video)
without playing until the 20 s stall reconnects, then the 12 s hold back:
~45 s of spinner for a ~15 s outage, several times on 2026-10-15.

- **Restart, not reconnect** (`onStuck` in PlayerScreen): buffering, and given
  15 s of video since the spinner came (`servedSecs` from StreamTask; a
  healthy start plays after ~12), the player is stopped and started again on
  the same proxy, which lists only its newest 3 segments for it (`trim`) so
  it starts at live. No new browser session, no hold back; once per spell of
  buffering, and the 20 s stall still reconnects if it didn't help. Seen
  working 2026-10-16: stuck 16 s after a 32 s jump, playing 1.2 s after the
  restart, ~20 s sooner than the old way.
- **A big jump restarts at once** (`onJumped`, 1.0.126): a still-playing
  player doesn't go over every jump. After an ~85 s outage the working link's
  picture was 80 s ahead (2026-10-17); the player raced through what it had
  ("going really fast"), stuck, buffered, then asked again for segments it
  had already played, a replay. So a jump of 30 s or more (`checkClock` sets
  StreamTask's `jumped` as the segment downloads, before the player asks for
  it) starts the player again at live the same way (20 s since 1.0.135: a
  25 s jump played over, 2026-10-19, and the player then asked again for
  segments it had played, a replay); once per jump, as the
  next segment, finishing out of order, reports it too (and a segment
  downloaded again isn't checked twice). Smaller jumps it plays over, and one
  it runs dry at is still onStuck's. Tested with a staged 18 s skip (threshold
  lowered for the test): jump seen, playing again 1.3 s later.
  Jumps add up over 30 s (2026-10-29): TNF's source skipped 5.5, 9, 10 and
  6 s within 20 s, each played over, and together they did what one big jump
  does: the player raced ("major speedup"), asked again for segments it had,
  and ran dry with its cushion thrown away (black, past the pause before
  running dry). So 20 s in all within 30 s counts as one jump.
  Each pair of neighbors in the list is compared once (`clockGap`, when the
  second of the two is here), not each segment with the one before it in
  time (2026-11-01): finishing out of order after an 18 s hole, the three
  segments after it each measured from the one before the hole, read as 24,
  21 and 18 s, added up past 20, and started the player again twice, 30 s
  apart (14:18:52 and 14:19:22), the second over a hole long played over;
  each restart put the poster up and threw away the cushion.
- **A restart drops what was going to the old player.** Stopped mid-segment,
  that player stops reading, and `sendAll` waited out its 10 s for it while
  the whole proxy served nothing: the new player sat on its spinner, then
  onStuck restarted it again (14 s, in the test). Each connection now carries
  the start of the player it came from (`startedAgain`, counted by
  `restartAtLive`), and a send to an older one is dropped as soon as it
  stalls.
- **No answer holds up the proxy** (1.0.132). Even so, a restart after a dry
  spell sat ~12 s: the *new* player asked for a segment and didn't read it at
  first, and the one-at-a-time send waited out its 10 s, then again, while
  nothing else was answered (not even the proxy's own playlist fetch), until
  the stall reconnected. Now each answer goes out as fast as its connection
  takes it (`respond` sends until the socket is full, `pumpAll` sends the rest
  every turn of the loop, polling every 5 ms while any is pending), and is
  dropped if it's for an older start of the player or takes nothing for 15 s.
  Tested (a staged dry spell: the list held still until the player had been
  dry 8 s, then the held segments released): playing 1.3 s after the
  restart instead of the ~12 s wait and a reconnect.
- **Stuck needs 2 s too** (1.0.132): after a dry spell the source can come
  back with several segments at once, so the 15 s of video arrived in a
  moment; `onStuck` now also waits for it to stay unplayed 2 s (a player that
  goes on by itself does within ~1 s; one that doesn't, didn't in the tests,
  so the restart is right). Staged: source back to playing in 4.2 s.
- **No replay after a jump's restart** (1.0.133). `restartAtLive` lists the
  newest 3 segments, and Roku's player starts at the top of the list, so it
  showed again the two it had just played (~10 s), every time (the log's
  sequence numbers: playing 748-749, asking 750 with the jump; restarted on
  748-750, it asked 748, 749, 750; 2026-10-19). Listing only what it hadn't
  had doesn't do: with fewer than 3 the player started over, spinner and all,
  as soon as the list grew. So the 3 stay, StreamTask says how much of them
  from the top the player has had (`skipSecs`), and once it plays PlayerScreen
  seeks on past that (and half a second, or it fetched the last one again).
  Tested with a staged 15 s jump: playing ~2 s after the restart, past the
  seek ~1 s later, then on; no replay. Only after a jump (the player was
  playing): a stuck player showed none of what it took, so that's game not
  yet seen, and a stuck restart plays it.
- **A big gap restarts while still paused, on the newest few** (2026-11-08).
  RedZone stalled every few minutes that afternoon, each time coming back
  with 7-10 segments (21-30 s) gone. Three things went wrong around the
  restart, and one more turned up testing it:
  1. The jump was only seen once the segment after the gap was read, which
     waited for the player to ask: it went on again at the old spot for 2 s,
     then started over behind the poster (13:43, one stall and two spinners).
     Now a playlist that comes back with missed segments adding up to 20 s
     (the jump threshold) says so at once (`jumped`), while the TV is still
     paused before running dry; the same gap read later from the segments
     isn't said again (30 s).
  2. The restarted player was served the last playlist as it was, when the
     source was slow to answer (often, in those stalls): its top was from
     before the gap, and the player stuck there 15-18 s, then a second start
     and a full fill (13:39, and the first staged test). The trim to the
     newest 3 is now applied to the last playlist before it's served
     (`trimLast`), redone from the link before if it's changed since.
  3. After the seek past what it had shown, the start was never filled and its
     sound stayed off (the "playing" after the seek was skipped as still
     seeking): "no audio?" until it ran dry ~50 s later. Now that "playing"
     fills the start and unmutes. And the poster stays up through that seek
     rather than dropping for a moment and coming back (the "flash").
  Tested with a staged 33 s freeze (every playlist answer dropped): restart
  at the missed gap while paused, playing 2 s later, no second start. Then
  live at 14:05: paused 14:05:39, restarted at the gap 14:05:54, filled,
  playing 14:06:09, one spinner. Again at 14:19 after a 20 s stall: restart
  at the 33 s jump, a new link, playing 14 s later with sound.
  4. Paused at the very edge of what it has, a restart costs nothing, so there
     a playlist that comes back with 10 s or more missed (`gap`, short of the
     20 s jump) restarts at live too, rather than resuming at the old spot and
     skipping. Only while paused before running dry; the 15 s guard applies.
  5. Paused before running dry, the stall's 20 s counted only what the player
     had been handed, so a segment StreamTask got ahead of it didn't count:
     it reconnected 1.4 s after one came, as ppv's stall ended (14:28:41),
     19 s more of spinner. Now what StreamTask holds for the player
     (`readySecs`) growing starts the 20 s again too.
  6. Segments listed but gone (failed after their tries) count toward `gap`
     too, in a row since the last one that came, within one start: paused at
     the edge with 10 s or more of them gone, it restarts at live rather than
     play its last seconds and skip or stall. Not during a start's fill (a
     restart already; gone ones still adding up would restart it every 15 s).
     Tested with a staged 30 s of gone segments (2026-11-12, TNF): paused
     20:24:45, "16 s missed or gone", restarted at once behind the poster,
     playing 20:24:56 as segments came again. The TV also logs what the
     in-hand count said when the player buffers or the picture sits still
     2 s while not paused, for a TV that ran dry unpaused.
  7. The stall's 20 s didn't come twice after item 5 went in: 355 s of
     spinner with nothing coming (2026-11-08 15:29), and 36 s through the
     MNF 404s (2026-11-09 22:37); before it, it came at 20.0 s even with
     playlists answering. Nothing else starts the 20 s again without a log
     line, so item 5's count was suspect: it included the player's position.
     It now counts only what StreamTask got (`servedSecs` + `readySecs`), the
     same thing while the position holds still, and both ways of starting the
     20 s again log it ("more came while paused"). Staged 45 s still playlist
     (2026-11-12): stalled at 20.0 s, reconnected, playing 32 s after the
     pause; the old count didn't move in it either, so the cause is still
     open, and the logs will say what starts it next time.
  8. Found (2026-11-13, GSW-SAS, twice in 2 min): one segment answered 504
     for 100 s. Paused at 0.8-1 s in hand, then "more came while paused
     (4.004 s)" ~0.4 s after every playlist, ~10 times: segments downloaded
     past the missing one drop out of `readySecs` as the list moves on, and
     a newer one comes, so the sum dips by a segment and comes back with
     nothing the player can use, and each comeback started the 20 s again.
     45 s into the pause the Roku gave up on its own (likely its request for
     the missing segment), went to buffering and blanked to the poster
     ("spinner on thumbnail"); 40 s later "at a segment that's gone"
     restarted it. The count now starts the 20 s again only past the most
     it has had in this pause, so a dip and comeback doesn't, and the 20 s
     reconnect comes before the Roku blanks. Installed mid-game on the
     second freeze, not yet seen in a freeze.
  9. A paused player that asks for nothing (2026-11-15 00:36): paused at
     0.5 s in hand; StreamTask got a segment per playlist (41 s in 39 s, all
     real), the player kept asking for playlists but took no segment, so its
     own count never grew and nothing let it on again. 42 s in, its paused
     spot fell out of the 45 s list (`longerWindow`): it went to buffering
     and the poster ("spinner on thumbnail"), asked only for the newest
     segments, and the stall reconnected 20 s later (70 s of spinner in
     all). Both blankings so far came 42-45 s into a pause, which fits the
     45 s list. Now, paused with nothing taken for 5 s, it goes on again
     once what it has plus what's waiting untaken (`readySecs`) makes the
     cushion, even with too little in the player for the "buffer full"
     case: playing gets it to ask. That day it would have gone on ~12 s in.
     If the player still doesn't take them, it runs dry and the stall's 20 s
     reconnects as before. The pause's dim also stayed up over the poster,
     itself darkened, so it was darker until the reconnect took the dim down
     (user: "double dimmed, it got brighter at one point"); the poster coming
     up now takes it down.
  10. Segments missed after a comeback (2026-11-16 23:02): paused at 1 s,
     the source came back with 4 segments in a row and the player went on
     with 21 s in hand; 4 s later the next playlist had skipped 4 segments
     ("missed 4 segment(s)"), a jump, and `onJumped` started it again at
     live behind the poster, throwing away 17 s it had. Staged on the TV
     (2026-11-18: hold back the newest 5 segments, then drop them, a 20 s
     cut in the picture): playing with 5.5 and 3.9 s in hand, the Roku
     played straight over it both times, no buffering, the picture just
     cutting ahead ("it cut"). The same cut with the list frozen first, so
     it arrived with the player buffering at the edge: it took 16 s past
     the cut and never played, and the stall reconnected 20 s on, as the
     old notes say. So a jump missed from the playlist while it's playing
     with 3 s or more in hand is left alone; at the edge, and for jumps in
     the picture's clock (raced over, TNF), it starts again as before.
     Seeking past the gap in the same player wasn't needed; its start time
     for a segment (`streamingSegment.segStartTime`) reads as an unsigned
     -1 on this TV anyway. Its in-hand count stays right over the cut: the
     same cut with 12 s in hand, then the list frozen 15 s on, and it paused
     before running dry at 0.87 s as usual, no buffering (the old worry
     that video past a jump isn't usable cushion, from two dry runs after
     clock jumps, doesn't hold for a cut missed from the playlist). The
     stall's reconnect came 20 s into that pause, once, as `dryGot` (item 8)
     means it to.
  11. Item 9's nudge, looping (2026-11-29 14:31): a segment missed while
     the source was slow, then 17 s later the picture stopped for 2 s (the
     hole), and the player never asked for another segment. Paused before
     running dry at 0.6 s; 5 s on, "15 s more here it isn't asking for: on
     again"; half a second of play and it was low again, so paused again,
     each new pause's "more came" (`dryGot` starts over per pause) starting
     the stall's 20 s again. Ten rounds, a minute of spinner, its count
     sliding to -2.9 s, until it went to buffering and the stall reconnected
     20 s later. Now, played on twice in a row with nothing taken before it
     runs low again, it reconnects (that day ~14:31:54, not 14:32:46). Twice,
     so a nudge it answers just after its half second of play still counts.
     Seen at 15:46 the same day with nothing logged before it (segments
     every 3 s, no miss): paused, two ignored nudges, reconnected 11 s in,
     playing 28 s in, "really clunky". So with 6 s or more here untaken, the
     nudge comes 1.5 s into the pause, not 5 (the source is fine, it's the
     player); and the cure is a new player on the same link at live
     (`restartAtLive`, no new browser session, which took 4.5 s), the full
     reconnect only if it happens again within a minute. StreamTask also
     logs, once per spell, the last segment the player took and the playlist
     it's offered when it asks for playlists but no segment for 8 s (or 3
     segment lengths, if longer: at 8 s flat it went off on a healthy 12.7
     Mbps stream of 5 s segments, 2026-11-30) with 6 s here, to find out
     why it stops.
  12. Ran dry unpaused, black, with "3.4 s in hand" (2026-12-03 20:20:05,
     TNF): 18 s missed in a playlist stall had restarted it at live
     (20:19:07). The new start was counted from the restart's first moment,
     but the old player runs on behind the poster until it's stopped (~0.5
     s later), and a segment it asked for in that time (20:19:07.2) was
     counted as the new player's. It then sat unread until it was dropped
     ("stopped taking", 20:19:24), still counted, so at the next stall the
     TV thought it had 3.4 s left when it had ~0.4, didn't pause, and the
     Roku blanked. The new start now counts from when the old player is
     stopped (onSwap), so what it asked for is the old player's: not
     counted, and dropped at once. A first try took a dropped answer's
     segment off the count instead; on 2026-12-06 13:16:43 it took off 9 s
     the new player did have (it had asked for two of them too), so the TV
     thought it had 6 s less than it did: likely why it paused at 13:20:02
     with "0.9 s in hand" and 15 s here that the player wasn't asking for. The same drops came right after earlier restarts too (11-29
     14:33:06): likely what the old "in-hand count after a jump" runs dry
     were.
  13. Paused and nudged 8 times in 20 s (2026-12-06 14:23:24-14:23:45):
     the count said 0.3-0.8 s in hand while the player held ~13 s (15 s
     here it wasn't asking for, and it played on between pauses). Three
     holes in the picture's clock since the last restart (a missed segment
     at 13:56:10, 3 s; clock skips at 14:03:39 and 14:03:48, 3 and 6 s):
     the player's position jumps each, and nothing counted them, so the
     count fell 12 s short. The nudge-then-restart never came, as the
     player took a segment during each nudge. A hole between two segments
     next to each other in the list is now counted as in hand with the
     segment after it (`noteHole`, `creditHole`), only when the player now
     running asked for the one before it too, and only up to 20 s (past
     that it starts again at live). PlayerScreen leaves each such
     hole (`hole` field) out of the count until the position jumps over
     it: the Roku player either freezes at a hole and then jumps, or plays
     straight across with no jump (8 s holes, 2026-12-12 17:14:44), and
     counted ahead the second left the count 8 s high and it ran dry
     (17:23:05). A jump adds back only as much as holes left out account
     for (`holeOwed`); placing holes by where they should be, a few seconds
     off, had read jumps as crossings, and the count fell to 0.5 s with
     18 s in the player (2026-12-13 17:18: five pauses, then a new player).
  14. Dropped HD for SD with 12.7 s in hand, playing fine (2026-12-06
     16:11:25): 3 s segments came in 4.0-4.8 s, three slow in 20 s found
     a fresh link, three more on it read as the video's servers crawling,
     and it fell back at once. The fallback for a crawl now waits until
     the player is short (paused before running dry, buffering, or under
     tvCrawlShortSecs in hand); till then the crawl is remembered for
     tvCrawlHoldMs, and running short or stalling within that falls back
     then. The start's fill pause isn't short (2026-12-10 01:47:50: HD
     taken back crawled 14 s in with ~20 s in hand and fell back at once). The HD offer back took two back checks a minute apart, and the
     first one's segment was itself slower than it plays (16:12:45), so it
     hadn't come by 16:14.
  15. Holes and backward clocks evened out before the player sees them
     (2026-12-13 to 12-24). A hole froze the picture for its length and half
     a second more, the spinner late on and late off. `closeHole` sends every
     segment after it with its clock moved back by the hole (`shiftClock`,
     `shiftFor`), so the missing seconds are skipped with no freeze. A clock
     that goes back (0.5-20 s) is moved on the same way: left, the player
     races through the video covered twice with its position standing still,
     a speedup under the freeze spinner (12-24 22:47; staged with made-up
     segments only, not yet seen corrected on a real stream). Only when no
     later segment has gone to the player: moved after that, it sped through
     them (12-17 20:30:50). Else a hole is counted as in 13. So after missed
     segments the later ones wait, 3 s at most, for the two around the hole
     (`holdFor`, `mustWait`), and the first after it is fetched at once: it
     had come last, 1 s after three later ones had gone, and the picture froze
     3.5 s with 20 s in hand (12-25 22:18:36). A segment's end
     is read from its last frame (`segEnd`), as the list's length can be off.
     The segment beside it is found past any repeats (`stampBeside`), and
     across a new link.
  16. The places of segments in the list were all forgotten every 400, so
     ones still listed got new, later ones and looked like a 3 s hole that
     wasn't there; closing it made the video overlap and speed up (12-24
     22:42:05, after ~20 min). `forgetOldPlaces` drops only the old ones.
  17. The spinner stuck over a moving picture for a minute (12-23 21:08): a
     hold took over from a pause before running dry without ending it, and
     the count, at -4 s after a jump nothing measured, never reached the
     cushion. The hold ends the pause, and a count below nothing while
     playing starts again from the cushion.
  When the source's list skips segments, could another of its servers fill the
  gap? A temporary, log-only check (`startPeek`, in v1.0.182, since removed)
  looked 27 times: the other server still listed every skipped segment 7 times,
  some of them 4 times, none 16 times, and took 3-10 s to answer as a rule. Not
  built.
- **A failed start leaves nothing running** (2026-11-11). ppv's segments
  were all refused by their CDN ("unauthorized resource", every game). Two
  things were left over from the start that failed: its "0%" stayed up between
  the lines of the message, and its stall watch kept running, so 20 s later it
  "reconnected" (The stream stalled, 0%) over the message for the last stream
  tried. A failure or reconnect now takes the start's percent down
  (`hideFill`), and a stream that's failed stops its stall watch.
- **Nothing left to fall back to: the round again every 30 s** (2026-11-11,
  all three apps). Once every stream of the game has failed, the final
  screen (TV) or "This stream is unavailable" (phone/desktop) now says
  "Trying again every 30s." and does: the whole round again from the stream
  that failed last, as OK / Retry would, until one plays or Back
  (`player.outageRetrySecs`). Normal fallback is untouched: it only runs when
  nothing's left. A site outage (2026-11-08) recovered only by picking the
  stream again by hand. Tested on the TV during ppv's segment outage
  (rounds at 30 s, refused each time). Phone/desktop didn't reach it in that
  outage: their player skips refused segments rather than failing.
  From the stream *picked* since 2026-12-03, not the one that failed last:
  started from that one, it became the stream picked, so the one really
  picked was never looked for again. Before TNF the feeds 404'd until both
  came up at once (19:37); the round, from SD (last to fail), played SD and
  never offered HD. TV (`retryStream`, also OK) and phone/desktop (`_picked`;
  their Retry button still reloads the page).
- **Start times a minute early, TV** (2026-12-03). `matchSeconds` divided
  the match's milliseconds (a LongInteger from the JSON) by `1000#`, and the
  answer came out as a single-precision Float, its seconds rounded to 128:
  8:15 PM read 8:14 (20:14:40), 8:00 read 7:59 (19:59:44). Whole-number
  division now. Phone/desktop were right (Dart ints).
- **The stream site down: wait on the stream** (2026-11-12, all three apps).
  ppv's stream pages were all down ~6 min (2026-11-08 12:04): the TV went
  through its reconnects, then fell back to other streams on the same site,
  then the final screen. Now a page that hasn't given a playlist (TV) or
  played (phone/desktop) `player.pageLoadSecs` (25 s) after loading has the
  site checked: its page and its front page fetched directly, 8 s each; both
  with no answer (or a server error) is the site down (a stream that's gone
  still has a page that loads, and a refusal is an answer). Then the player
  says "Couldn't reach the stream site. Trying again every 30s." over the
  poster and waits on the stream it was playing, with no fallback (they're
  all on that site): every `outageRetrySecs` it checks the site first and
  loads the stream again once it answers. Not counted as a try or a failure.
  The TV's next try checks the site before a browser session
  (`siteWasDown`). Phone/desktop also check before their reloads mid-game
  (`_healNow`), and their page now has a limit at all: a page whose site
  didn't answer took 2.5 min to say "no-stream". Desktop's error page says
  "no-stream" every ~25 s meanwhile; one that comes once the site's back
  loads the same stream again rather than falling back. Tested with the
  page sent to an address that doesn't answer for 75 s: phone (emulator)
  down at 41 s, the message, checks every 30 s, the same stream playing 6 s
  after the site answered; desktop the same. TV (2026-11-12, NBA): no
  playlist at 25 s, down at 41 s, the message; 30 s on, the site checked
  first (still down, then answering), and the same stream playing 8 s after
  it answered.
- **Deep audio: caught by ear, fixed with a fresh decoder** (2026-11-12,
  desktop). Twice on dprec11 (2026-10-17, 2026-11-12) the game's sound went
  deep (and garbled) and stayed so until a fresh player. Both times the source
  was clean (ordinary AAC-LC 48 kHz stereo, the right frame count per
  segment), the video played at 1x, other apps' sound was fine, and on
  10-17 the audio hls.js handed the browser decoded cleanly elsewhere. A seek
  to where it was (the browser's decoder reset) didn't help either time;
  hls.js reattaching the video (`recoverMediaError`: a new MediaSource, so new
  decoders) cured it in 1-2 s with no reload. What sets it off is unknown:
  nothing in the log lined up, and one suspect (hls.js describes AAC-LC as
  HE-AAC on Chrome, plain on Android, where it's never happened) didn't
  reproduce (a test tone through hls.js in Edge, with stray SBR data in 1 and
  in 50 frames, stayed at pitch). So the page listens: every
  `player.audioCheckSecs` (15) it decodes one segment's audio on its own (a
  fresh decoder) and compares the centre of its spectrum with what the player
  puts out while that segment plays (a Web Audio analyser on the video).
  `audioCheckMisses` (3) checks in a row off by more than `audioCheckPercent`
  (below 70% of it, or above it by the same factor) get `recoverMediaError`;
  off again straight after, it's the measuring, and checks stop for that
  stream. The video's sound goes through Web Audio only once the audio context
  runs (a suspended one would silence it). Each segment's audio format is
  logged when it changes (all platforms), for what precedes the next one.
  Desktop only: the phone's never had it. Tested on the desktop (TNF): 22
  checks of normal play read 0.90-1.12 of the source (heard every 80 ms; one
  sample every 200 ms wandered 0.71-1.42); forced deep sound (half speed,
  pitch not kept) read ~0.5 three times (player 686, 414, 974 Hz against 1226,
  834, 1749), got a fresh decoder, and was right again (reattaching resets the
  speed, as it would the decoder); kept deep through it, the check stopped.
- **A freeze shows it's working** (2026-11-12, phone/desktop). A freeze left
  a still frame with nothing on it until the 20 s reconnect ("stuck on a
  static frame for a long time", TNF, four ~15-35 s freezes from the source's
  slow segments). Now, as the TV shows its pause before running dry: once a
  freeze mid-game has lasted `player.freezeSpinnerMs` (1 s; shorter ones pass
  unnoticed), the picture dims (`freezeDimPercent`, 60, which the TV now
  reads too) with the app's spinner over it, under the title bar and pill;
  gone the moment it plays. In the page (`#appFreeze`), so one version for
  both. Tested by stopping the downloads mid-game: desktop and phone
  (emulator) dimmed with the spinner as the buffer ran out, and cleared as
  it played again.
- **No replay after running dry** (1.0.135). Starting again after it ran dry
  at the end of the list, the player sometimes goes back and shows again what
  it played (~10-20 s; 2026-10-17, -18 and -19): rewinding inside what it has,
  with no segment asked for (2026-10-19 20:51), or asking again for segments
  it played (seven times in 25 s, 2026-10-19 23:03). Tried first: once it's
  dry, dropping the segments it had from the list: dry again 5 s later (too
  little listed), so not kept. Now PlayerScreen notes the position when it
  runs dry mid-game (`spellPos`), and if it plays again more than 3 s before
  that, seeks on to it (`checkReplay`, as it plays and a second on, since the
  position can lag; once per spell; not after `restartAtLive`, which starts at
  the top of its list on purpose). Instead of a replay: a spinner while the
  video comes. The staged dry spell never produced the rewind (the player got
  stuck instead), so tested with a staged 10 s rewind while playing: back to
  where it was in 0.4 s, then on. `askSegment` logs "the player asked again
  for a segment it had".
- **Jammed with nothing on but the poster** (2026-12-28 22:07). The source sent
  one segment twice running, and the player took the second copy and then
  nothing more, though it kept asking for playlists (so `checkQuiet` saw it
  asking). Paused before running dry, it ran dry anyway; `resumeFromDry` then
  told it to play on while it was buffering, which took down the spinner and
  stopped the stall timer, and with no change of state nothing brought them
  back. Now both stay when it's buffering, and if it's buffering 3 s after
  being told to play on, 6 s or more here and none taken, `checkJam` starts it
  again at live on the same link. Staged by leaving the player's segment
  requests unanswered: 10 s of poster, 6 of them the hold, where the stall's
  20 s and a reconnect came before. The staged player ran dry just after it
  was told to play on, not before, so the spinner and the timer staying are
  not seen working yet.
- **The second copy never reaches the player** (`leaveOutCopy`, 2026-12-29).
  Sent on, a copy showed the same seconds twice (2026-12-24 22:47) or jammed the
  player (the 22:07 above). It's only known to be a copy once downloaded, and by
  then the player has read its place in the list, so the place stays and stands
  for the segment after it, each later one moves up, and the last waits for the
  next new segment (`giveOwed`). The player sees one segment come late, usually
  by a segment's length, then video that carries on. A copy brings no new video,
  so that much less is in hand either way. The same goes for video a new link
  lists again under a later number. Each copy still counts as a repeat, so six
  in 90 s give the stream up as before. It can't be left out once a later one
  has gone to the player, so segments asked for together are now answered in
  order, waiting up to 1 s for an earlier one (`waitsItsTurn`); an original more
  than that behind its copy still plays twice. Checked by running the app's own
  code off the TV against staged repeats and stalls (17 kinds), and staged on
  the TV (Rockets-Lakers, 1080p60): one copy played straight through; four
  running left the player ~16 s on one segment, which it sat out, with a 1.5 s
  pause when what it had in hand ran out. Not yet seen on a real repeat.
- **Skips are said on screen** (2026-12-29, the user's idea: a jump could be the
  stream's or the broadcast's). "Skipped 8 s" in the top corner for
  `tvSkipNoteMs`, for `tvSkipNoteSecs` or more left out. A label, not the short
  spinner first suggested: a spinner only goes over a still picture or the
  poster, and it reads as a stall. A closed hole has no jump in the position, so
  StreamTask works out where the player reaches it, from the clock of the first
  segment that player was given (`noteSkip`), not from the in-hand count, which
  has run seconds off. A hole left open shows as the position jumping
  (`onPosition`), but the picture then stands still for as long as the hole
  (4.5 s for 4 s) before it cuts, with a spinner over it. That one isn't said (the
  user's call): the label is for silent skips, and the spinner already says
  something went wrong. Not said either: a cut the source makes without a break in its clock (nothing to see it
  by), or one behind the poster. Staged on the TV (Rockets-Lakers): closed holes
  of 8 and 4 s said within 0.5 s of where they were worked out to be, and an open
  one jumped where its place was worked out to be. TV only.
- **A break the source marks** (2026-12-30, `noteBreak`). Both HD feeds of a
  game sent one 4 s segment over and over for about two minutes. The first copy
  was kept from the player, the later ones weren't, with nothing logged: the
  list had silently gone back to the source's own. Only a discontinuity (or an
  end) in the playlist does that, so it's taken as the cause, though the
  playlist itself wasn't seen; it's logged now. The mark is taken out, the list
  stays the proxy's own, and a clock that's over 20 s off across a mark is
  carried on from the segment before (`closeHole`, no "Skipped" label: it says
  nothing about how much is missing). Without a mark, over 20 s is handled as
  before. Checked off the TV by running these functions against a fake source;
  not seen on a real break yet. TV only.
- **A segment listed twice** (2026-12-28). `longerWindow` told new segments
  from old by the source's number alone. Just after a switch to a new link the
  player asked for a segment it had just been given, 0.1 s after a playlist, as
  it does for a newly listed one, so the numbering had most likely slipped by
  one. The picture stood still 1.2 s where that segment ended, then sped up. A
  segment whose address is already in the list is now left out, and the ones
  after it move up a number; each counts as a sign of trouble (`noteTrouble`).
- **A player that goes quiet** (2026-11-04). After ppv's clock went back
  (2026-11-01 16:21), the player asked again for two segments it had played,
  the TV paused before running dry, and then the player asked for nothing at
  all, not even the playlist. The proxy only fetches when asked, so everything
  went quiet with the source answering all along: the 20 s stall, a fresh link
  (16 s) and the start fill, 54 s off the picture. Now StreamTask counts the
  player's requests (`asks`, also bumped each half second while one is still
  being answered, so a slow segment isn't silence), and PlayerScreen's
  `checkQuiet` starts the player again at live on the same link when, short of
  picture mid-game (spinning, or paused before running dry, where a healthy
  player keeps asking; not while filling at the start or holding), nothing
  has come for `tvQuietRestartMs` (8 s) or 2 segment lengths if longer
  (`segSecs`). A healthy player's requests came up to 6.3 s apart on NFL
  Network's ~4.8 s segments, so it waits 10 s there. Once per spell, as
  `onStuck`; if the restart doesn't help, the stall reconnects as before.
  Tested with a temporary patch that stopped answering the player 75 s in:
  restarted 10 s after the pause, playing again with the cushion ~25 s after
  the picture stopped (the start fill is most of that).
- **Tried and dropped:** marking the jump in the player's list
  (`#EXT-X-DISCONTINUITY`): the Roku's player went back to the top of the
  list, replayed it, then played garbled, fast and silent, and froze. Listing
  a segment only once its clock had been checked (to mark it in time).
  Counting downloaded segments not yet asked for as "stuck": some the player
  never asks for, and it restarted 3 s into a plain source stall.
- **Logged:** `checkClock` reads each segment's first timestamp as its
  download finishes and logs "picture clock jumps ahead N s" (comparing with
  the segment just before it in time, as downloads finish out of order), and
  every line of the debug console starts with the time of day (`logTime()`),
  which is what showed which step of a slow start or a long spinner took the
  time.

## Debugging recipe

`AndroidWebViewController.enableDebugging(true)` is not enabled in the committed
code — add it temporarily. Then:

```bash
adb shell cat /proc/net/unix | grep -o "webview_devtools_remote_[0-9]*"
adb forward tcp:9333 localabstract:webview_devtools_remote_<pid>
curl -s http://localhost:9333/json/list
```

That gives a CDP WebSocket URL. `Page.addScriptToEvaluateOnNewDocument` runs
code *before* any page script, which is strictly more than the app can do via
`onPageStarted` — useful for proving whether an injected fix could ever work
before spending a build cycle on it. `Debugger.scriptParsed` +
`Debugger.getScriptSource` will dump `eval`'d code that hooking `eval` and
`Function` misses.

`AndroidWebViewController.setOnConsoleMessage` forwards page console output to
`debugPrint`, which shows up in `adb logcat`.

## Emulator caveats

The x86 emulator decodes video in software and will rebuffer on streams that are
fine on a real device. Judge playback by whether `currentTime` advances at
roughly wall-clock rate over ~10s, not by how it looks.
