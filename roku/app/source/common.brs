' Shared by the scenes and the tasks. Mirrors lib/src/theme.dart (dark) and the
' helpers in lib/src/widgets/match_widgets.dart.

' The app's colours, the same as the phone app's dark theme: from
' shared/app_data.json, via source/generated/app_data.brs.
function theme() as Object
    return appPalette()
end function

' Saved data (recents, remembered quality, failed marks) is kept per backend:
' a switch starts it afresh rather than offering the old site's matches and
' links (Backend.savedKey in the phone app).
function savedSection(name as String) as String
    return name + "." + appBackend().name
end function

' One of the app's lists from the backend in use, for ApiTask (see
' backend.brs): kind sports, live, all, popular, counts, sport (a: sport id),
' or stream (a: source, b: match id).
function backendUrl(kind as String, a = "" as String, b = "" as String) as String
    return "backend:" + kind + "/" + a + "/" + b
end function

' ---- UI builders -----------------------------------------------------------

function mkFont(file as String, size as Integer) as Object
    f = CreateObject("roSGNode", "Font")
    f.uri = "pkg:/fonts/" + file
    f.size = size
    return f
end function

' Condensed display face (titles, names, numbers) and the body face.
function condensed(weight as String, size as Integer) as Object
    return mkFont("BarlowSemiCondensed-" + weight + ".ttf", size)
end function

function bodyFont(size as Integer, medium = false as Boolean) as Object
    if medium then return mkFont("roboto-medium.ttf", size)
    return mkFont("roboto-regular.ttf", size)
end function

function mkLabel(parent as Object, text as String, font as Object, color as String, x as Float, y as Float, w as Float, h as Float, align = "left" as String) as Object
    l = parent.createChild("Label")
    l.text = text
    l.font = font
    l.color = color
    l.translation = [x, y]
    l.width = w
    l.height = h
    l.horizAlign = align
    l.vertAlign = "center"
    return l
end function

' A turning ring in place of "Loading..." text, centred on (cx, cy).
function mkSpinner(parent as Object, cx as Float, cy as Float) as Object
    s = parent.createChild("BusySpinner")
    s.translation = [cx - 36, cy - 36]   ' images/spinner.png is 72px
    s.poster.uri = "pkg:/images/spinner.png"
    s.poster.blendColor = theme().primary
    s.spinInterval = 1
    s.control = "start"
    return s
end function

function mkPoster(parent as Object, uri as String, x as Float, y as Float, w as Float, h as Float, blend = "" as String) as Object
    p = parent.createChild("Poster")
    p.uri = uri
    p.translation = [x, y]
    p.width = w
    p.height = h
    p.loadDisplayMode = "scaleToFit"
    if blend <> "" then p.blendColor = blend
    return p
end function

' Labels centre their line box, not their capitals, and the two faces sit
' differently in that box (measured on a Roku TV screenshot): Barlow's capitals
' ~0.04em below its centre, Roboto's ~0.1em above. capsShift is how far the
' capitals' centre is from the box's; things placed beside text go by it, so
' they line up with the letters instead of the box.
function capsShift(face as String, size as Float) as Float
    if face = "body" then return -0.1 * size
    return 0.04 * size
end function

' Top y for something ih tall beside label l, centred on l's capitals.
function besideY(l as Object, ih as Float, face as String, size as Float) as Float
    r = l.boundingRect()
    return r.y + r.height / 2 - ih / 2 + capsShift(face, size)
end function

' Barlow in a Label: the line box is 1.2em tall and the baseline 0.96em below
' its top (measured on a Roku). baselineOf gives a centred label's baseline;
' topOnBaseline where to put an auto-height label (height 0) so its text sits
' on that baseline — for two sizes side by side, like "LIVE 3".
function baselineOf(labelY as Float, labelH as Float, size as Float) as Float
    return labelY + (labelH - 1.2 * size) / 2 + 0.96 * size
end function

function topOnBaseline(baseline as Float, size as Float) as Float
    return baseline - 0.96 * size
end function

' Roboto in a Label sits differently: its baseline is 0.28em below the centre of
' the label's box (measured). Top y for a Roboto label of height boxH whose text
' should sit on `baseline` — e.g. "English" beside "Stream 1".
' opticalLift raises the text above the exact baseline where it would otherwise
' look low: small grey text beside large bold coloured text (e.g. after LIVE).
function bodyTopOnBaseline(baseline as Float, boxH as Float, size as Float, opticalLift = 0 as Float) as Float
    return baseline - boxH / 2 - 0.28 * size - opticalLift
end function

' A rounded rectangle (9-patch), tinted.
' The black behind the player's overlays (title bar, streams pill and row,
' fallback note): shared/app_data.json's overlayPercent as a colour.
function overlayColor() as String
    a = UCase(StrI(Int(appPlayer().overlayPercent * 255 / 100 + 0.5), 16))
    if Len(a) < 2 then a = "0" + a
    return "0x000000" + a
end function

function mkCard(parent as Object, x as Float, y as Float, w as Float, h as Float, color as String, image = "card" as String) as Object
    p = parent.createChild("Poster")
    p.uri = "pkg:/images/" + image + ".9.png"
    p.translation = [x, y]
    p.width = w
    p.height = h
    p.blendColor = color
    return p
end function

' ---- formatting -------------------------------------------------------------

' The user did something (a key, the cursor moving). The background refresh
' waits for a quiet spell; see MainScene's onFreshTimer.
sub noteInput()
    m.global.lastInput = CreateObject("roDateTime").AsSeconds()
end sub

' Sport names as North Americans say them (shared/app_data.json). Only the names
' change: the ids, which requests and icons use, stay as the API has them.
' Renames the parsed /api/sports list in place.
sub renameSports(sports as Dynamic)
    if type(sports) <> "roArray" then return
    renamed = appSportDisplayNames()
    for each s in sports
        if s.id <> invalid and renamed.DoesExist(s.id) then s.name = renamed[s.id]
    end for
end sub

' "1080p60 · 8.5 Mbps" from {height, fps, mbps}; "" if there's nothing yet.
' Frame rates snap to the nearest usual one within 10% (the timestamps they're
' read from jitter); near none, the label leaves the frame rate out rather than
' show a wrong one. The same rule as the phone app's snapFps.
function qualityText(q as Dynamic) as String
    if q = invalid or q.mbps = invalid or q.mbps <= 0 then return ""
    tenths = Int(q.mbps * 10 + 0.5)
    rate = (tenths \ 10).ToStr() + "." + (tenths mod 10).ToStr() + " Mbps"
    if q.height = invalid or q.height <= 0 then return rate
    fps = 0
    off = 0.1
    if q.fps <> invalid and q.fps > 0 then
        for each s in [24, 25, 30, 50, 60]
            d = Abs(q.fps - s) / s
            if d < off then
                off = d
                fps = s
            end if
        end for
    end if
    res = q.height.ToStr() + "p"
    if fps > 0 then res = res + fps.ToStr()
    return res + " · " + rate
end function

' What a stream measured when it was last played, or "". Kept for two days
' (a stream only lasts its match), and only the latest 40, since the registry
' is small.
function qualityLabel(embedUrl as String) as String
    s = CreateObject("roRegistrySection", savedSection("quality"))
    if not s.Exists(embedUrl) then return ""
    v = ParseJson(s.Read(embedUrl))
    if v = invalid or v.label = invalid then return ""
    if CreateObject("roDateTime").AsSeconds() - v.at > 2 * 86400 then return ""
    return v.label
end function

sub saveQuality(embedUrl as String, label as String)
    s = CreateObject("roRegistrySection", savedSection("quality"))
    now = CreateObject("roDateTime").AsSeconds()
    s.Write(embedUrl, FormatJson({label: label, at: now}))
    keys = s.GetKeyList()
    if keys.Count() > 40 then
        oldest = ""
        oldestAt = now + 1
        for each k in keys
            v = ParseJson(s.Read(k))
            at = 0
            if v <> invalid and v.at <> invalid then at = v.at
            if at < oldestAt then
                oldest = k
                oldestAt = at
            end if
        end for
        if oldest <> "" then s.Delete(oldest)
    end if
    s.Flush()
end sub

' Streams that failed (never started, or the reconnects gave up), remembered
' like their quality, for player.failedForMinutes or until they play (as the
' phone app's StreamFailures). The lists say so where the quality goes.
function failedAt(embedUrl as String) as Integer
    s = CreateObject("roRegistrySection", savedSection("failed"))
    if not s.Exists(embedUrl) then return 0
    at = Val(s.Read(embedUrl))
    if CreateObject("roDateTime").AsSeconds() - at >= appPlayer().failedForMinutes * 60 then return 0
    return at
end function

' "Failed just now", "Failed 12 min ago", "Failed 2 hr ago", or "".
function failedNote(embedUrl as String) as String
    at = failedAt(embedUrl)
    if at = 0 then return ""
    ago = CreateObject("roDateTime").AsSeconds() - at
    t = appPlayerText()
    if ago < 60 then return t.failedJustNow
    if ago < 3600 then return t.failedMinutesAgo.Replace("{n}", (ago \ 60).ToStr())
    return t.failedHoursAgo.Replace("{n}", (ago \ 3600).ToStr())
end function

sub markFailed(embedUrl as String)
    s = CreateObject("roRegistrySection", savedSection("failed"))
    now = CreateObject("roDateTime").AsSeconds()
    ' Drop the expired ones, so the section stays small.
    for each k in s.GetKeyList()
        if now - Val(s.Read(k)) >= appPlayer().failedForMinutes * 60 then s.Delete(k)
    end for
    s.Write(embedUrl, now.ToStr())
    s.Flush()
end sub

sub clearFailed(embedUrl as String)
    s = CreateObject("roRegistrySection", savedSection("failed"))
    if not s.Exists(embedUrl) then return
    s.Delete(embedUrl)
    s.Flush()
end sub

' ---- streams ---------------------------------------------------------------

' Adds to each of `matches` the sources the site's other lists give the same
' game. They disagree (2026-10-10: Alabama-Georgia had golf on the full and
' football lists but not the live one; Oklahoma-Texas had admin only on the
' live one), and a working source shouldn't go missing because one list left it
' out. `others`: parsed lists, any of them invalid if they didn't load.
sub mergeSources(matches as Object, others as Object)
    byId = {}
    for each mt in matches
        if mt.id <> invalid and type(mt.sources) = "roArray" then byId[mt.id] = mt
    end for
    for each list in others
        if type(list) = "roArray" then
            for each o in list
                mt = invalid
                if o.id <> invalid then mt = byId[o.id]
                if mt <> invalid and type(o.sources) = "roArray" then
                    for each s in o.sources
                        have = false
                        for each t in mt.sources
                            if t.source = s.source and t.id = s.id then have = true
                        end for
                        if not have then mt.sources.Push(s)
                    end for
                end if
            end for
        end if
    end for
end sub

' "ESPN", or "ESPN 2" for a source's second stream: as the player names
' streams (StreamInfo.name in the phone app).
function streamName(s as Object) as String
    src = s.source
    if src = invalid then src = ""
    if Len(src) > 0 then src = UCase(Left(src, 1)) + Mid(src, 2)
    if s.streamNo <> invalid and Int(s.streamNo) > 1 then return src + " " + Int(s.streamNo).ToStr()
    return src
end function

' "Admin 1 (HD)"
function streamLabel(s as Object) as String
    tag = "SD"
    if s.hd = true then tag = "HD"
    return streamName(s) + " (" + tag + ")"
end function

' The player's wording (shared/app_data.json) with {stream} filled in.
function playerText(key as String, stream = "" as String) as String
    t = appPlayerText()[key]
    if t = invalid then return ""
    return t.Replace("{stream}", stream)
end function

' Games played recently and the stream each was watched on, newest first, for
' the player's streams row (as lib/src/player/recents.dart). One per game. The
' match is kept slim: the registry is small.
function recentGames() as Object
    s = CreateObject("roRegistrySection", savedSection("recents"))
    if not s.Exists("list") then return []
    list = ParseJson(s.Read("list"))
    if type(list) <> "roArray" then return []
    return list
end function

sub recordRecent(match as Object, stream as Object)
    keep = appPlayer().recentsKept
    slim = {id: match.id, title: match.title, category: match.category, date: match.date, poster: match.poster, backdrop: match.backdrop, teams: match.teams, sources: match.sources}
    entry = {match: slim, stream: {id: stream.id, streamNo: stream.streamNo, language: stream.language, hd: stream.hd, embedUrl: stream.embedUrl, source: stream.source}, at: nowSeconds()}
    list = [entry]
    for each r in recentGames()
        if list.Count() >= keep then exit for
        if r.match <> invalid and r.match.id <> match.id then list.Push(r)
    end for
    s = CreateObject("roRegistrySection", savedSection("recents"))
    s.Write("list", FormatJson(list))
    s.Flush()
end sub

function formatViewers(n as Dynamic) as String
    if n = invalid then return ""
    n = Int(n)
    if n < 1000 then return n.ToStr()
    if n < 10000 then
        tenths = Int((n + 50) / 100)          ' round to one decimal
        return (tenths \ 10).ToStr() + "." + (tenths mod 10).ToStr() + "k"
    end if
    return Int((n + 500) / 1000).ToStr() + "k"
end function

' Match dates are unix milliseconds, beyond 32 bits (a LongInteger from the
' JSON). Divided by 1000# the answer came out as a single-precision Float, its
' seconds rounded to 128: 8:15 PM showed as 8:14 and 8:00 as 7:59
' (2026-12-03). Whole-number division for a LongInteger, a Double otherwise.
function matchSeconds(match as Object) as Integer
    d = match.date
    if d = invalid then return 0
    t = type(d)
    if t = "roLongInteger" or t = "LongInteger" or t = "roInt" or t = "Integer" then
        s% = d \ 1000&
        return s%
    end if
    dd# = d
    return Int(dd# / 1000#)
end function

function nowSeconds() as Integer
    return CreateObject("roDateTime").AsSeconds()
end function

' Started, or starting within 15 minutes.
function isLiveNow(match as Object) as Boolean
    return matchSeconds(match) <= nowSeconds() + 15 * 60
end function

' "7:00 PM" today, otherwise "SAT OCT 10 · 7:00 PM".
function matchTimeLabel(match as Object) as String
    ' 24/7 channels have no start time (0), which would read as Dec 31, 1969.
    if matchSeconds(match) <= 0 then return "24/7"
    dt = CreateObject("roDateTime")
    dt.FromSeconds(matchSeconds(match))
    dt.ToLocalTime()
    now = CreateObject("roDateTime")
    now.ToLocalTime()
    h = dt.GetHours()
    ampm = "AM"
    if h >= 12 then ampm = "PM"
    h = h mod 12
    if h = 0 then h = 12
    mins = dt.GetMinutes().ToStr()
    if Len(mins) = 1 then mins = "0" + mins
    t = h.ToStr() + ":" + mins + " " + ampm
    if dt.GetYear() = now.GetYear() and dt.GetMonth() = now.GetMonth() and dt.GetDayOfMonth() = now.GetDayOfMonth() then return t
    months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    days = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"]
    return days[dt.GetDayOfWeek()] + " " + months[dt.GetMonth() - 1] + " " + dt.GetDayOfMonth().ToStr() + " · " + t
end function

' ---- API data ---------------------------------------------------------------

function sportIcon(category as String) as String
    name = appSportIcons()[category]
    if name = invalid then name = appDefaultSportIcon()
    return "pkg:/images/icons/" + name + ".png"
end function

' The event's poster, for matches without teams (as Backend.posterUrl in the
' phone app). ppv.st gives full addresses.
function posterUrl(match as Object) as String
    p = match.poster
    if p = invalid or p = "" then return ""
    if Left(p, 4) = "http" then return p
    return ""
end function

' The biggest picture of the match there is, for behind the player while it
' has none (the adapter's backdrop, else the poster); "" for none.
function backdropUrl(match as Object) as String
    b = match.backdrop
    if b <> invalid and Left(b, 4) = "http" then return b
    return posterUrl(match)
end function

' A team badge's image, as {uri, crop}, or invalid for none (the badge then
' shows the sport icon). "logo<n>:<poster>" (posterLogos in backend.brs) is a
' team's logo on the game's poster: crop is where (left, top, width, height as
' fractions of the poster). No backend has badges of its own yet; one that
' does adds its ids here, as Backend.badgeImage in the phone app.
' The disc drawn at this size, where there is one (images/disc_<n>.png, made by
' tools/make_assets.py): scaled down from the 128 px one, the TV dropped its
' soft edge and the circle came out jagged (2026-11-04).
function discUri(size as Float) as String
    n = Int(size + 0.5)
    for each k in [12, 44, 52, 64, 80]
        if k = n then return "pkg:/images/disc_" + n.ToStr() + ".png"
    end for
    return "pkg:/images/disc.png"
end function

function badgeImage(badge as Dynamic) as Dynamic
    if badge = invalid or badge = "" then return invalid
    if Left(badge, 4) <> "logo" then return invalid
    colon = Instr(1, badge, ":")
    if colon < 6 then return invalid
    n = Val(Mid(badge, 5, colon - 5))
    crops = appBackend().logoCrops
    if n >= crops.Count() then return invalid
    return {uri: Mid(badge, colon + 1), crop: crops[n]}
end function

' The two teams in the order the title names them — the API's home/away does
' not always match the title. Invalid when the match has no teams.
function orderedTeams(match as Object) as Dynamic
    if match.teams = invalid then return invalid
    home = match.teams.home
    away = match.teams.away
    if home = invalid or away = invalid or home.name = invalid or away.name = invalid then return invalid
    ih = Instr(1, match.title, home.name)
    ia = Instr(1, match.title, away.name)
    if ih > 0 and ia > 0 and ia < ih then return [away, home]
    return [home, away]
end function

' The backend's sources, best first (shared/app_data.json; unknown ones last).
function sourceRank(source as String) as Integer
    order = appSourceOrder()
    for i = 0 to order.Count() - 1
        if order[i] = LCase(source) then return i
    end for
    return order.Count()
end function

function sourceDescription(source as String) as String
    v = appSourceDescriptions()[LCase(source)]
    if v = invalid then return ""
    return v
end function

' Viewer totals by match id, from /api/matches/live/popular-viewcount.
function viewerCounts(json as Dynamic) as Object
    counts = {}
    if type(json) <> "roArray" then return counts
    for each c in json
        if c.id <> invalid and c.viewers <> invalid then counts[c.id] = c.viewers
    end for
    return counts
end function

' Attach viewer counts, then float counted matches to the top, most-watched
' first; the rest keep the API's order. A game not started yet keeps the count
' its list came with: ppv counts people waiting, and a big crowd means its feed
' is already up (RedZone, ~2,000 at 12:5x on 2026-11-08, sat last until 1:00).
function withViewers(matches as Dynamic, counts as Object) as Object
    counted = []
    rest = []
    if type(matches) <> "roArray" then return []
    for each mt in matches
        if counts.DoesExist(mt.id) then
            mt.viewers = counts[mt.id]
            counted.Push(mt)
        else if mt.viewers <> invalid then
            counted.Push(mt)
        else
            rest.Push(mt)
        end if
    end for
    counted.SortBy("viewers", "r")
    counted.Append(rest)
    return counted
end function

' ---- settings -----------------------------------------------------------------

' The WebDriver server (Selenium standalone Chrome), e.g. "http://192.168.1.20:4444".
function getDriver() as String
    s = CreateObject("roRegistrySection", "settings")
    if s.Exists("driver") then return s.Read("driver")
    return ""
end function

sub setDriver(url as String)
    s = CreateObject("roRegistrySection", "settings")
    s.Write("driver", url)
    s.Flush()
end sub

' This build's version, e.g. "1.0.80" (the release workflow stamps the
' manifest); "" for a local build, whose manifest says 0.x.
function appVersion() as String
    v = CreateObject("roAppInfo").GetVersion()
    if Left(v, 2) = "0." then return ""
    return v
end function

' Whether version a (e.g. "1.0.81") is newer than b, comparing the numbers.
function isNewerVersion(a as String, b as String) as Boolean
    x = a.Split(".")
    y = b.Split(".")
    n = x.Count()
    if y.Count() < n then n = y.Count()
    for i = 0 to n - 1
        if x[i].ToInt() <> y[i].ToInt() then return x[i].ToInt() > y[i].ToInt()
    end for
    return x.Count() > y.Count()
end function

' Emoji out of match titles, with the spaces they leave: the TV's fonts have
' none, so each was a box ("🏈 🏈 🏈 NFL RedZone 🏈 🏈 🏈", 2026-10-25).
' (The phone and desktop show them.)
sub cleanTitles(list as Dynamic)
    if type(list) <> "roArray" then return
    for each mt in list
        if type(mt) = "roAssociativeArray" then
            if type(mt.title) = "roString" or type(mt.title) = "String" then mt.title = noEmoji(mt.title)
        end if
    end for
end sub

function noEmoji(s as String) as String
    out = ""
    dropped = false
    for i = 1 to Len(s)
        c = Mid(s, i, 1)
        a = Asc(c)
        if a >= &h1F000 or (a >= &h2600 and a <= &h27BF) or a = &hFE0F or a = &h200D or (a >= &hD800 and a <= &hDFFF) then
            dropped = true
        else
            out = out + c
        end if
    end for
    if not dropped then return s
    while Instr(1, out, "  ") > 0
        out = out.Replace("  ", " ")
    end while
    return out.Trim()
end function

' A game the same however it's listed: its two sides in either order, "vs" or
' "at" ("Dallas Cowboys vs Philadelphia Eagles" = "Philadelphia Eagles at
' Dallas Cowboys"); anything else, the title as is.
function gameKey(title as String) as String
    t = LCase(title).Trim()
    t = t.Replace(" at ", " vs ").Replace(" v ", " vs ").Replace(" vs. ", " vs ")
    sides = t.Split(" vs ")
    if sides.Count() <> 2 then return t
    a = sides[0].Trim()
    b = sides[1].Trim()
    if a > b then return b + "|" + a
    return a + "|" + b
end function
