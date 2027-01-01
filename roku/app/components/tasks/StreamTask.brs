sub init()
    m.top.functionName = "work"
end sub

sub say(s as String)
    print logTime(); "[stream] "; s
    m.top.status = s
end sub

sub fail(s as String)
    print logTime(); "[stream] error: "; s
    m.top.error = s
end sub

sub work()
    m.driver = m.top.driver
    m.sid = ""
    m.quitting = false
    ' For measure(): segment lengths from the playlists, recent bitrates, and
    ' what the first segments showed.
    m.segDur = {}
    ' What the player has in hand (servedSecs): each segment's place in the list
    ' (first seen), the ones this player asked for and is still waiting on, and
    ' ones handed over but not playable yet (an earlier one still coming). See
    ' countServed.
    m.segOrder = {}
    m.orderNext = 0
    m.pend = {}
    m.held = []
    m.counted = {}
    m.acctGen = 0
    ' Holes in the picture's clock, by the segment after them (see noteHole).
    m.holes = {}
    ' Holes closed (closeHole): from which place in the list, by how much the
    ' clock is moved back.
    m.shiftFrom = []
    ' Seconds left out where a hole was closed, by the segment after it, and
    ' where the player now running counts its position from (see noteSkip).
    m.skips = {}
    m.base = invalid
    m.baseGen = -1
    ' The latest place in the list sent to the player.
    m.servedMax = -1
    m.shiftLogged = 0
    ' After missed segments: the ones on either side of the hole, which the
    ' later ones wait for (see mustWait).
    m.hold = invalid
    ' Segment downloads (see "segments" below): by URL, which transfer belongs to
    ' which URL, what's already been served, and a counter for file names.
    m.dl = {}
    m.xferOf = {}
    m.served = {}
    m.fileSeq = 0
    ' The last few segments' picture clocks (checkClock).
    m.stamps = []
    ' Recent segments' video, to catch one sent again (see sameVideo).
    m.prints = []
    ' Segments repeating video already sent (see noteRepeat), and when.
    m.repeated = {}
    m.repeats = []
    ' A second copy kept from the player (see leaveOutCopy): which segment each
    ' listed one now stands for ("" while there's none for it yet), the
    ' requests waiting on those with none, the copies left out, and the segment
    ' the one just checked repeats ("" if none).
    m.standIn = {}
    m.owed = {}
    m.passed = {}
    m.copyOf = ""
    ' Segments the source marks a break before, by place (see longerWindow).
    m.breaks = {}
    ' The same by the segment's place in the list (checkClock's neighbors).
    m.stampAt = {}
    ' Recent jumps ahead ({at, gap}, at on m.jumpClock), added up (checkClock).
    m.jumps = []
    m.jumpClock = CreateObject("roTimespan")
    ' Each connection's start of the player (startedAgain when it connected).
    m.sockGen = {}
    ' Segments the source's server refused (403) before any played, with none
    ' fetched at all: two and the stream is given up at once (see onDownload).
    m.refused = 0
    m.anyGot = false
    ' Segments fetched by the page rather than directly (see addTransfer).
    m.viaPage = false
    m.anyServed = false
    m.refusedOut = false
    ' A download still running this long gets a second copy (shared with the
    ' phone and desktop apps, shared/app_data.json).
    m.stuckMs = appPlayer().stuckDownloadMs
    m.bitrates = []
    m.measured = 0
    m.height = 0
    m.fps = 0
    ' The last good playlist, and a new link being found (see playlist()).
    m.lastPlaylist = invalid
    ' The last segment the player asked for and when (see askPlaylist).
    m.segAsked = ""
    m.segAskedAt = invalid
    m.quietLogged = false
    ' The segments the player is offered, kept longer than the source lists
    ' them (see longerWindow()).
    m.win = invalid
    ' The playlist fetch under way (see askPlaylist) and the player's requests
    ' waiting on it.
    m.plFetch = invalid
    m.plWaiters = []
    m.minter = invalid
    m.mintTry = invalid
    ' Signs the link's server is struggling, and when we last went looking for
    ' another (see noteTrouble).
    m.trouble = []
    m.troubleClock = CreateObject("roTimespan")
    ' Slow segments close together, and when that last found a new link (see
    ' noteCrawl).
    m.crawl = []
    m.crawlAt = invalid
    m.crawlMint = false
    ' The newest segment the source's playlist lists, and since when (see
    ' noteListMoving).
    m.listNewest = -1
    m.listMoved = CreateObject("roTimespan")
    m.stillMintAt = invalid
    m.stillSaid = false
    ' How long the link has been the one in use (since this start or the
    ' last switch), and whether crawling on it has been said (noteCrawl).
    m.linkAge = CreateObject("roTimespan")
    m.cdnSaid = false
    m.roamAt = invalid
    ' How long after m.roamAt the next look may start, and how many new links
    ' in a row were turned down (onMinted).
    m.roamWaitMs = 0
    m.roamRefusals = 0
    m.roaming = false
    m.struggled = {}
    ' The link stopped answering altogether (see playlistFetched), and whether
    ' its new link has already been turned down once (onMinted).
    m.linkDead = false
    m.deadRetried = false
    m.port = CreateObject("roMessagePort")
    m.top.observeField("quit", m.port)

    ' Anything a previous run of the app left open (Home kills it mid-stream).
    ' Only the first stream of a run does this: after that, the remembered
    ' session can belong to a stream that's still winding down (a reconnect
    ' overlapping a slow fetch), and closing it under that stream crashed it.
    ' Streams close their own sessions when they finish.
    if not m.global.sessionsTidied then
        m.global.sessionsTidied = true
        closeRememberedSession()
    end if

    ' No internet (the server on the LAN may still answer): the player waits
    ' and tries again rather than counting this as the stream failing.
    if not siteReachable() then
        print logTime(); "[stream] "; hostOf(appBackend().api); " unreachable"
        m.top.error = "offline"
        return
    end if

    ' A link that doesn't answer may just be on one of the source's servers
    ' that has dropped the stream; a fresh session usually gets another. Three
    ' tries before calling the stream unavailable.
    ' The site was down last time: while it still is, say so at once rather
    ' than after a browser session's 25 s of looking.
    if m.top.siteWasDown and pageHostDown() then
        m.top.error = "sitedown"
        return
    end if

    for try = 1 to 3
        say("Starting a browser on the server...")
        if not openSession() then
            fail("Couldn't start a browser on " + m.driver + ".")
            return
        end if
        say("Loading the stream...")
        if not findPlaylist() then
            if not m.quitting then
                if pageHostDown() then
                    m.top.error = "sitedown"
                else
                    fail("The stream page didn't provide a playlist. Try another stream.")
                end if
            end if
            cleanup()
            return
        end if
        if pickMedia() then exit for
        cleanup()
        ' A stream that isn't broadcasting still hands over a playlist URL, which
        ' then answers "Not found". Say so, as the phone app does, rather than
        ' let the player fail with "an unexpected problem".
        if try = 3 or quitRequested() then
            if not m.quitting then fail("This stream is unavailable. Try another stream or source.")
            return
        end if
        print logTime(); "[stream] the link didn't answer: trying a fresh session"
    end for
    serve()
    cleanup()
end sub

function siteReachable() as Boolean
    x = CreateObject("roUrlTransfer")
    ' The backend's site (see DESIGN_NOTES, Backends).
    x.SetUrl("https://" + hostOf(appBackend().api) + "/")
    x.SetCertificatesFile("common:/certs/ca-bundle.crt")
    x.InitClientCertificates()
    port = CreateObject("roMessagePort")
    x.SetMessagePort(port)
    if not x.AsyncHead() then return false
    ev = wait(6000, port)
    if type(ev) <> "roUrlEvent" then
        x.AsyncCancel()
        return false
    end if
    ' Any HTTP status means it answered; negative codes are connection failures.
    return ev.GetResponseCode() > 0
end function

' The stream site itself down, not just this stream: neither its page nor
' the site's front page answers (no reply in 8 s, or a server error). A
' stream that's gone still has a page that loads. ppv's pages were all down
' ~6 min (2026-11-08 12:04), and the TV went through every stream, all on
' that site, to the final screen.
function pageHostDown() as Boolean
    if hostAnswers(m.top.embedUrl) then return false
    if hostAnswers("https://" + hostOf(m.top.embedUrl) + "/") then return false
    print logTime(); "[stream] the stream site ("; hostOf(m.top.embedUrl); ") isn't answering"
    return true
end function

function hostAnswers(url as String) as Boolean
    x =CreateObject("roUrlTransfer")
    port = CreateObject("roMessagePort")
    x.SetMessagePort(port)
    x.SetUrl(url)
    x.SetCertificatesFile("common:/certs/ca-bundle.crt")
    x.InitClientCertificates()
    x.AddHeader("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36")
    if not x.AsyncGetToString() then return false
    ev = wait(8000, port)
    if type(ev) <> "roUrlEvent" then
        x.AsyncCancel()
        return false
    end if
    ' Negative codes are connection failures; a refusal (403) is an answer.
    code = ev.GetResponseCode()
    return code > 0 and code < 500
end function

sub cleanup()
    if m.sid <> "" then closeSession(m.driver, m.sid)
    m.sid = ""
end sub

' ---- playlists --------------------------------------------------------------

' A playlist fetched by the page itself, with its entries pointed at this proxy.
' When the link stops working, a fresh one is found in the background
' (startMint) and the player gets the last good playlist meanwhile: it plays on
' through what it has, and carries on from the new link, which lists the same
' segments, without noticing. (Some sources' servers drop a stream every few
' minutes; reloading the page in the same session only gave the dead link back.)
function playlist(url as String) as Dynamic
    text = fetchInPage(url)
    if text = invalid then return invalid
    return rewritePlaylist(url, text)
end function

' The source's playlist with its entries pointed at this proxy.
function rewritePlaylist(url as String, text as String, again = false as Boolean) as String
    ' (again: the last one redone, from the link before if it's changed since.)
    main = (url = m.playlistUrl) or again
    esc = CreateObject("roUrlTransfer")
    out = []
    ' Each segment's length (its #EXTINF), for measure().
    if m.segDur.Count() > 100 then m.segDur = {}
    dur = 0
    segs = []
    for each line in text.Split(Chr(10))
        line = line.Trim()
        if Left(line, 8) = "#EXTINF:" then dur = Val(Mid(line, 9))
        if line <> "" and Left(line, 1) <> "#" then
            target = resolve(url, line)
            if Instr(1, LCase(target), ".m3u8") > 0 then
                line = "/pl?u=" + esc.Escape(target)
            else
                line = "/seg?u=" + esc.Escape(target)
                m.segDur[target] = dur
                if not m.segOrder.DoesExist(target) then
                    if m.segOrder.Count() > 400 then forgetOldPlaces()
                    m.segOrder[target] = m.orderNext
                    m.orderNext = m.orderNext + 1
                end if
                segs.Push(target)
            end if
        end if
        out.Push(line)
    end for
    prefetch(segs)
    if main then out = longerWindow(out)
    result = out.Join(Chr(10)) + Chr(10)
    if main then
        m.lastPlaylist = result
        m.lastSource = {url: url, text: text}
    end if
    return result
end function

' The places of segments long gone, dropped. Never all of them: the ones still
' listed were numbered again, after newer ones, so two segments in a row looked
' like they had a hole between them. Closing it (closeHole) sent the video
' after it over the video before it, and the player froze, then sped up
' (2026-12-24 22:42:05).
sub forgetOldPlaces()
    keep = {}
    for each u in m.segOrder
        if m.segOrder[u] >= m.orderNext - 200 then keep[u] = m.segOrder[u]
    end for
    m.segOrder = keep
end sub

' The player is starting again (trim): the last playlist redone with only the
' newest few, before it's served. Served as it was, the new player started at
' its top, before a 24 s gap, and stuck there (15-18 s, then a second start
' and a full fill: 2026-11-08 13:39 and 13:49, each with the source slow to
' answer, so the last one went out).
sub trimLast()
    if m.top.trim and m.lastSource <> invalid then rewritePlaylist(m.lastSource.url, m.lastSource.text, true)
end sub

' The playlist the player gets lists the last 45 s of segments, not just the
' few the source lists (some list only 12 s). With a high-bitrate stream the
' player's buffer fills before it holds that many seconds, so it asks for its
' next segment late; by then the source had dropped it from the list, and the
' player skipped ahead and froze the picture for as long, once a minute (a
' 12.5 Mbps admin stream, 2026-10-04). The source's servers still have the
' segments, so a late one is fetched as usual. Starts over when the link
' changes or the numbering jumps, and leaves alone playlists with an end.
'
' A break the source marks (#EXT-X-DISCONTINUITY: its encoder started over) is
' taken out, and the clock evened out across it instead (noteHole). Passed on,
' the player went back to the top of the list; and with the list left to the
' source from there, copies of video already sent went to the player.
'
' It also keeps the cushion a flaky stream earns: after a hang the player
' carries on from where it paused, behind live by the hang, and the segments
' it hasn't played stay listed, so the next hang plays through. (45 s leaves
' room for that and the player's own ~12 s; see PlayerScreen's holdBack for
' the cushion after a reconnect.)
function longerWindow(lines as Object) as Object
    keepSeconds = 45
    header = []
    items = []
    tags = []
    broke = false
    seq = -1
    for each line in lines
        if Left(line, 22) = "#EXT-X-MEDIA-SEQUENCE:" then seq = Mid(line, 23).Trim().ToInt()
        if line = "#EXT-X-ENDLIST" then
            m.win = invalid
            return lines
        end if
        if line = "" or Left(line, 30) = "#EXT-X-DISCONTINUITY-SEQUENCE:" then
            ' (nothing the player needs)
        else if line = "#EXT-X-DISCONTINUITY" then
            broke = true
        else if Left(line, 1) <> "#" then
            tags.Push(line)
            items.Push({lines: tags, dur: m.segDur[segTarget(line)]})
            tags = []
            if broke then noteBreak(segTarget(line))
            broke = false
        else if items.Count() = 0 and Left(line, 8) <> "#EXTINF:" and Left(line, 25) <> "#EXT-X-PROGRAM-DATE-TIME:" then
            header.Push(line)
        else
            tags.Push(line)
        end if
    end for
    if seq < 0 or items.Count() = 0 then
        m.win = invalid
        return lines
    end if
    ' Carry on from what's kept. The player gets our own numbering, one after
    ' another, so a jump in the source's never empties the list: when a slow
    ' answer meant we missed a segment or two, the player loses just those, not
    ' the older ones it's still playing (an emptied list made it skip, then again
    ' a minute later, 2026-10-04). Starts over only if the numbering restarts.
    w = m.win
    if w <> invalid then
        last = w.lastSrc
        if seq + items.Count() - 1 < last - 100 or seq > last + 100 then
            print logTime(); "[stream] playlist numbering restarted: starting the list over"
            w = invalid
        else if seq > last + 1 then
            missed = seq - last - 1
            print logTime(); "[stream] playlist: missed "; missed; " segment(s) while the source was slow"
            w.offset = w.offset - missed
            ' A gap that big is a jump (clockGap) the player won't play over:
            ' said now, not once the segment after it is read. That waited for
            ' the player to ask, so it went on again for 2 s at the old spot,
            ' then started over behind the poster (2026-11-08 13:43: one stall,
            ' two spinners).
            d = 0
            for each it in items
                if it.dur <> invalid and it.dur > d then d = it.dur
            end for
            if missed * d >= 20 then
                m.jumps = []
                m.gapSaidAt = m.jumpClock.TotalSeconds()
                m.top.jumpKind = "list"
                m.top.jumped = missed * d
            else if missed * d > 0 then
                m.top.gap = missed * d
                holdFor(w.items, items[0])
            end if
        end if
    end if
    if w = invalid then w = {offset: 0, lastSrc: seq - 1, items: []}
    ' A segment already in the list isn't added again under a new number: the
    ' source's numbering can slip, and the player played the same 4 s twice, a
    ' hitch and then a speedup (2026-12-28 21:35:20, just after a new link).
    ' The ones after it move up a number, so ours has no gap.
    listed = {}
    for each it in w.items
        listed[itemUrl(it)] = true
        listed[contentOf(itemUrl(it))] = true
    end for
    for i = 0 to items.Count() - 1
        src = seq + i
        if src > w.lastSrc then
            it = items[i]
            u = itemUrl(it)
            slot = firstOwed(w.items)
            if listed.DoesExist(u) or m.passed.DoesExist(u) then
                w.offset = w.offset - 1
                print logTime(); "[stream] listed again under a new number: left out "; tailOf(u)
                noteTrouble()
            else if slot <> "" then
                ' A listed segment is still owed its video (see leaveOutCopy).
                listed[u] = true
                w.offset = w.offset - 1
                giveOwed(slot, u)
            else
                listed[u] = true
                it.seq = src + w.offset
                w.items.Push(it)
            end if
            w.lastSrc = src
        end if
    end for
    ' The player is starting again (stuck, see PlayerScreen's onStuck): only the
    ' newest few, so it starts at live rather than at the top of the list
    ' (where it replayed the stream's first segments, 2026-10-15). It starts at
    ' the top of these 3, and those it has had it would show again (~10 s after
    ' every restart, 2026-10-18 and -19), so how long they last goes to
    ' PlayerScreen (skipSecs), which moves it past them once it plays. (Listing
    ' only the ones it hasn't had doesn't do: with fewer than 3, the player
    ' started over, spinner and all, as soon as the list grew.)
    if m.top.trim then
        m.top.trim = false
        while w.items.Count() > 3
            w.items.Shift()
        end while
        had = 0
        for i = 0 to w.items.Count() - 2
            it = w.items[i]
            if not m.served.DoesExist(contentOf(itemUrl(it))) or it.dur = invalid then exit for
            had = had + it.dur
        end for
        m.top.skipSecs = had
        if had > 0 then print logTime(); "[stream] starting again on "; Int(had); " s it has had: to be skipped"
    end if
    total = 0
    for each it in w.items
        if it.dur <> invalid then total = total + it.dur
    end for
    while w.items.Count() > 1 and w.items[0].dur <> invalid and total - w.items[0].dur >= keepSeconds
        total = total - w.items[0].dur
        w.items.Shift()
    end while
    m.win = w
    out = []
    for each line in header
        if Left(line, 22) = "#EXT-X-MEDIA-SEQUENCE:" then line = "#EXT-X-MEDIA-SEQUENCE:" + w.items[0].seq.ToStr()
        out.Push(line)
    end for
    for each it in w.items
        out.Append(it.lines)
    end for
    return out
end function

' The source's address in one of our /seg?u= lines.
function segTarget(line as String) as String
    return CreateObject("roUrlTransfer").Unescape(Mid(line, 8))
end function

' The source marks a break before segment u.
sub noteBreak(u as String)
    k = segPlace(u).ToStr()
    if m.breaks.DoesExist(k) then return
    if m.breaks.Count() > 100 then m.breaks = {}
    m.breaks[k] = true
    print logTime(); "[stream] the source marks a break before "; tailOf(u)
end sub

' Whether the source marks a break anywhere from segment a to b (the one before
' b can be a copy left out, with the mark on it).
function breakBetween(a as String, b as String) as Boolean
    for p = segPlace(a) + 1 to segPlace(b)
        if m.breaks.DoesExist(p.ToStr()) then return true
    end for
    return false
end function

' The source's address of a segment in the window (longerWindow's items).
function itemUrl(it as Object) as String
    return segTarget(it.lines[it.lines.Count() - 1])
end function

' The player asked for the playlist. It gets the source's newest if that comes
' within a moment (it takes ~100 ms), else the last good one: the source is
' sometimes slow to answer (17 s, several times on 2026-10-04), and waiting
' held up the whole proxy, so the player couldn't get even the segments it had
' in hand and showed the spinner. Now it plays on through what it has. A fetch
' that fails twice finds a new link, as before. Starting, it waits for the
' first.
function askPlaylist(sock as Object) as Boolean
    ' Asking for playlists but no segment in 8 s (or 3 segment lengths, if
    ' longer) with 6 s or more here for it: the player that stopped asking
    ' (2026-11-29 14:31, 15:46; once after a missed segment, once with
    ' nothing logged before it). What it last took and what it's being
    ' offered, once per spell, to see why. At 8 s flat it went off on a
    ' healthy 12.7 Mbps stream of 5 s segments, its buffer full (2026-11-30
    ' 20:58:50, 9 s between asks).
    quietMs = 8000
    if m.top.segSecs * 3000 > quietMs then quietMs = m.top.segSecs * 3000
    if m.segAskedAt <> invalid and not m.quietLogged and m.segAskedAt.TotalMilliseconds() >= quietMs and m.top.readySecs >= 6 then
        m.quietLogged = true
        print logTime(); "[stream] the player takes no segment ("; Int(m.segAskedAt.TotalMilliseconds() / 1000); " s), "; m.top.readySecs; " s here; last it took: "; Right(m.segAsked, 100)
        if m.lastPlaylist <> invalid then
            for each line in m.lastPlaylist.Split(Chr(10))
                if line <> "" then print "    "; Right(line, 110)
            end for
        end if
    end if
    trimLast()
    if m.plFetch = invalid then startPlaylistFetch(false)
    at = invalid
    if m.lastPlaylist <> invalid then at = CreateObject("roTimespan")
    m.plWaiters.Push({sock: sock, at: at})
    return false
end function

sub startPlaylistFetch(retry as Boolean)
    js = fetchScript()
    x = CreateObject("roUrlTransfer")
    x.SetMessagePort(m.port)
    x.SetUrl(m.driver + "/session/" + m.sid + "/execute/async")
    x.AddHeader("Content-Type", "application/json")
    x.RetainBodyOnError(true)
    x.SetRequest("POST")
    f = {x: x, id: x.GetIdentity().ToStr(), url: m.playlistUrl, started: CreateObject("roTimespan"), retry: retry, slow: false}
    m.plFetch = f
    if not x.AsyncPostFromString(FormatJson({script: js, args: [m.playlistUrl]})) then playlistFetched(f, invalid)
end sub

' Every turn of the loop: a fetch with no answer in 8 s has failed, and a
' player that has waited 1.5 s gets the last playlist.
sub checkPlaylist()
    f = m.plFetch
    if f <> invalid and f.started.TotalMilliseconds() > 8000 then
        f.x.AsyncCancel()
        print logTime(); "[stream] playlist fetch: no reply from the server"
        playlistFetched(f, invalid)
        return
    end if
    if m.lastPlaylist = invalid then return
    if m.plWaiters.Count() > 0 then trimLast()
    keep = []
    for each w in m.plWaiters
        if w.at <> invalid and w.at.TotalMilliseconds() > 1500 then
            if f <> invalid and not f.slow then
                f.slow = true
                print logTime(); "[stream] playlist slow: serving the last one meanwhile"
                noteTrouble()
            end if
            answerPlaylist(w.sock, m.lastPlaylist)
        else
            keep.Push(w)
        end if
    end for
    m.plWaiters = keep
end sub

' The page's answer (from the loop's roUrlEvent): the playlist's text or invalid.
sub onPlaylistEvent(ev as Object)
    if ev.GetInt() <> 1 then return
    f = m.plFetch
    text = invalid
    json = ParseJson(ev.GetString())
    v = invalid
    if json <> invalid then v = json.value
    if not isString(v) then
        if v = invalid then print logTime(); "[stream] playlist fetch: no reply from the server" else print logTime(); "[stream] playlist fetch: "; Left(FormatJson(v), 200)
    else
        nl = Instr(1, v, Chr(10))
        body = Mid(v, nl + 1)
        if nl = 0 or Left(v, nl - 1) <> "200" or Left(body, 7) <> "#EXTM3U" then
            print logTime(); "[stream] playlist fetch: "; Left(v, 60)
        else
            text = body
        end if
    end if
    playlistFetched(f, text)
end sub

sub playlistFetched(f as Object, text as Dynamic)
    m.plFetch = invalid
    if quitRequested() then return
    ' The link changed meanwhile: ask the new one.
    if f.url <> m.playlistUrl then
        if m.plWaiters.Count() > 0 then startPlaylistFetch(false)
        return
    end if
    if text = invalid then
        if not f.retry then
            print logTime(); "[stream] retrying playlist fetch"
            startPlaylistFetch(true)
            ' A new link meanwhile, not after the retry fails too: that waited
            ' ~8 s more, and the TV ran dry 1-5 s before the new link came
            ' (2026-11-01 20:27 and 20:36, 2026-11-02 23:20). Should the retry
            ' answer, it's taken only if it's on another server, as when a
            ' server struggles (noteTrouble).
            if m.minter = invalid then
                m.roaming = not m.linkDead
                m.roamAt = m.troubleClock.TotalMilliseconds()
                m.roamWaitMs = appPlayer().tvRoamEveryMs
                m.struggled[hostOf(m.playlistUrl)] = m.roamAt
                startMint("the playlist didn't answer")
            end if
            return
        end if
        ' Dead now: any new link will do, though one on a server that's been
        ' struggling only after another try (onMinted).
        m.roaming = false
        m.linkDead = true
        startMint()
        if m.lastPlaylist <> invalid then print logTime(); "[stream] serving the last playlist while a new link is found"
        trimLast()
        result = m.lastPlaylist
    else
        result = rewritePlaylist(f.url, text)
        m.linkDead = false
        noteListMoving(text)
        print logTime(); "[stream] playlist "; f.started.TotalMilliseconds(); " ms"
    end if
    for each w in m.plWaiters
        answerPlaylist(w.sock, result)
    end for
    m.plWaiters = []
end sub

sub answerPlaylist(sock as Object, text as Dynamic)
    if text = invalid then
        respond(sock, "502 Bad Gateway", "text/plain", invalid)
    else
        ba = CreateObject("roByteArray")
        ba.FromAsciiString(text)
        respond(sock, "200 OK", "application/vnd.apple.mpegurl", ba)
    end if
    finish(sock)
end sub

' A new link from a fresh browser session (MintTask), while this one keeps
' serving. One at a time, and not more often than every 10 seconds.
sub startMint(why = "the link stopped working" as String, again = false as Boolean)
    if m.minter <> invalid or quitRequested() then return
    if not again and m.mintTry <> invalid and m.mintTry.TotalSeconds() < 10 then return
    ' (Trying again counts on from the first try, for the log.)
    if not again then m.mintTry = CreateObject("roTimespan")
    print logTime(); "[stream] "; why; ": finding a new one"
    m.minter = CreateObject("roSGNode", "MintTask")
    m.minter.driver = m.driver
    ' The page this session plays (for a nested source, the inner one already
    ' found), so the minter doesn't look it up again.
    m.minter.embedUrl = pageUrl()
    ' The server being left: a new link there is passed over (see MintTask).
    ' Not for crawling segments: any fresh link will do (see noteCrawl).
    if not m.crawlMint then m.minter.avoid = hostOf(m.playlistUrl)
    m.minter.observeField("result", m.port)
    m.minter.control = "run"
end sub

' A link whose server struggles while still answering: playlists slow enough
' that the player gets the last one, or the picture's clock skipping ahead.
' The site hands each fresh link one of several servers, and on 2026-11-01
' (RedZone at kickoff) the busiest skipped 6-9 s of the game every minute and
' kept the TV near dry, while a fresh link on another answered in ~0.2 s with
' nothing skipped. So enough of these close together find a new link in the
' background, as a dead link does, and switch only if it's on another server,
' and not one that struggled lately (a switch landed on the worst again,
' 13:36, and froze 7 s at 13:39). (shared/app_data.json, tvRoam*.)
sub noteTrouble()
    p = appPlayer()
    now = m.troubleClock.TotalMilliseconds()
    recent = []
    for each t in m.trouble
        if now - t <= p.tvRoamWindowMs then recent.Push(t)
    end for
    recent.Push(now)
    m.trouble = recent
    if recent.Count() < p.tvRoamTroubles or m.minter <> invalid then return
    if m.roamAt <> invalid and now - m.roamAt < m.roamWaitMs then return
    m.roamAt = now
    m.roamWaitMs = p.tvRoamEveryMs
    m.trouble = []
    m.roaming = true
    m.struggled[hostOf(m.playlistUrl)] = now
    startMint("the link's server (" + hostOf(m.playlistUrl) + ") is struggling")
end sub

' Segments crawling: tvCrawlSegments that needed a second copy (slow past
' stuckDownloadMs) within tvCrawlWindowMs find a new link in the background,
' on any server, and switch to it: the player plays on, and the segments it
' asks for next come by the new link. ppv's segments are on a CDN by signed
' URLs; on 2026-11-30 (20:52:58) every one crawled, second copies too (one
' took 26 s), the TV paused at 20:53:13 and spun until the stall's reconnect,
' whose new link on the same server brought them in 2.6 s: 47 s of spinner,
' where a new link at the third slow one (20:53:11) would have come with
' video still in hand. In the logs kept since 11-08, three in 20 s came only
' then and in the CDN outage of 11-21, never on a healthy stream. At most
' every tvRoamEveryMs.
sub noteCrawl()
    p = appPlayer()
    now = m.troubleClock.TotalMilliseconds()
    recent = []
    for each t in m.crawl
        if now - t <= p.tvCrawlWindowMs then recent.Push(t)
    end for
    recent.Push(now)
    m.crawl = recent
    ' On a link found within tvCrawlFreshLinkMs (a start, a reconnect, or a
    ' switch for crawling), another new one won't help: crawling on a fresh
    ' link is the video's servers. On 2026-11-30 (22:48-22:58) every link on
    ' every server crawled; each reconnect found a new link 5 s in, which
    ' only started the stall's 20 s again, and three reconnects took ~3 min
    ' each time before SD. So say so (cdnCrawl: PlayerScreen falls back at
    ' once), when the slow ones span tvCrawlSpreadMs, not one burst: a start
    ' asks for several segments at once, and on a slower connection they
    ' share it.
    if m.linkAge.TotalMilliseconds() < p.tvCrawlFreshLinkMs then
        if not m.cdnSaid and recent.Count() >= p.tvCrawlSegments and now - recent[0] >= p.tvCrawlSpreadMs then
            m.cdnSaid = true
            print logTime(); "[stream] segments crawling on a link "; Int(m.linkAge.TotalMilliseconds() / 1000); " s old: the video's servers, not the link"
            m.top.cdnCrawl = m.top.cdnCrawl + 1
        end if
        return
    end if
    if recent.Count() < p.tvCrawlSegments or m.minter <> invalid then return
    if m.crawlAt <> invalid and now - m.crawlAt < p.tvRoamEveryMs then return
    m.crawlAt = now
    m.crawl = []
    m.crawlMint = true
    startMint("segments crawling (" + recent.Count().ToStr() + " slow in " + Int(p.tvCrawlWindowMs / 1000).ToStr() + " s)")
    if m.minter = invalid then m.crawlMint = false
end sub

' A playlist that answers, quickly even, but lists nothing new: noteTrouble
' hears only slow or missing answers, so the TV waited out the stall's 20 s.
' On 2026-12-06 (13:43:12-13:43:38) playlists came every 4 s in ~0.1 s with
' one new segment in ~25 s; it paused, spun, reconnected, and a fresh session
' on the same server had segments at once (~35 s of spinner and poster; 16 s
' of nothing new 2026-10-31 14:34, two pauses). So tvListStillMs with nothing
' new finds a new link in the background, on any server, and switches to it,
' as crawling segments do: well before the TV runs dry. Not on a link found
' within tvCrawlFreshLinkMs (still there, it's the source itself), and at most
' every tvRoamEveryMs.
sub noteListMoving(text as String)
    seq = -1
    n = 0
    for each line in text.Split(Chr(10))
        line = line.Trim()
        if Left(line, 22) = "#EXT-X-MEDIA-SEQUENCE:" then
            seq = Mid(line, 23).Trim().ToInt()
        else if line <> "" and Left(line, 1) <> "#" then
            n = n + 1
        end if
    end for
    if seq < 0 or n = 0 then return
    newest = seq + n - 1
    ' Moved on, or numbered anew (a new start of the source's list).
    if m.listNewest < 0 or newest > m.listNewest or newest < m.listNewest - 100 then
        m.listNewest = newest
        m.listMoved.Mark()
        m.stillSaid = false
        return
    end if
    p = appPlayer()
    still = m.listMoved.TotalMilliseconds()
    if still < p.tvListStillMs or m.minter <> invalid then return
    if m.linkAge.TotalMilliseconds() < p.tvCrawlFreshLinkMs then
        if not m.stillSaid then print logTime(); "[stream] nothing new in the playlist for "; Int(still / 1000); " s on a link "; Int(m.linkAge.TotalMilliseconds() / 1000); " s old: the source itself"
        m.stillSaid = true
        return
    end if
    now = m.troubleClock.TotalMilliseconds()
    if m.stillMintAt <> invalid and now - m.stillMintAt < p.tvRoamEveryMs then return
    m.stillMintAt = now
    ' (Any server, and switched to, as for crawling.)
    m.crawlMint = true
    startMint("the playlist stopped moving (" + Int(still / 1000).ToStr() + " s with nothing new)")
    if m.minter = invalid then m.crawlMint = false
end sub

' The new link, if there is one: use it and its session from here on.
sub onMinted(r as Object)
    m.minter = invalid
    m.crawlMint = false
    if r = invalid or r.sid = invalid then
        print logTime(); "[stream] couldn't find a new link"
        m.roaming = false
        return
    end if
    if m.roaming then
        m.roaming = false
        host = hostOf(r.url)
        at = m.struggled[host]
        if host = hostOf(m.playlistUrl) or (at <> invalid and m.troubleClock.TotalMilliseconds() - at < appPlayer().tvRoamAvoidMs) then
            print logTime(); "[stream] the new link is on a server that's been struggling ("; host; "): keeping this one"
            closeSession(m.driver, r.sid)
            ' Free to try again at the next signs of trouble after the first
            ' one turned down (the next may land elsewhere), then a step
            ' longer each time, up to tvRoamEveryMs: with every server
            ' struggling, it looked every 25-40 s for 20 min and was offered
            ' a struggling one each time (2026-11-04, 21:38-21:51).
            m.roamRefusals = m.roamRefusals + 1
            m.roamAt = m.troubleClock.TotalMilliseconds()
            m.roamWaitMs = (m.roamRefusals - 1) * appPlayer().tvRoamRetryStepMs
            if m.roamWaitMs > appPlayer().tvRoamEveryMs then m.roamWaitMs = appPlayer().tvRoamEveryMs
            if m.roamWaitMs > 0 then print logTime(); "[stream] "; m.roamRefusals; " new links in a row turned down: next look in "; m.roamWaitMs / 1000; " s at the earliest"
            return
        end if
    else if m.linkDead and not m.deadRetried then
        ' The dead link's new one on a server that's been struggling, maybe
        ' the dead one again: try once more before taking it. On 2026-11-01
        ' (20:46:58) one on vishnu, which had struggled all night, didn't
        ' answer either: ~20 s of an 85 s spinner.
        host = hostOf(r.url)
        at = m.struggled[host]
        if at <> invalid and m.troubleClock.TotalMilliseconds() - at < appPlayer().tvRoamAvoidMs then
            print logTime(); "[stream] the new link is on a server that's been struggling ("; host; "): trying once more"
            closeSession(m.driver, r.sid)
            m.deadRetried = true
            startMint("the link stopped working", true)
            return
        end if
    end if
    m.linkDead = false
    m.deadRetried = false
    m.roamRefusals = 0
    old = m.sid
    m.trouble = []
    m.linkAge.Mark()
    m.cdnSaid = false
    m.crawl = []
    m.listNewest = -1
    m.listMoved.Mark()
    m.stillSaid = false
    m.sid = r.sid
    m.playlistUrl = r.url
    rememberSession(m.driver, m.sid)
    closeSession(m.driver, old)
    print logTime(); "[stream] switched to a new link after "; m.mintTry.TotalMilliseconds(); " ms: "; Left(m.playlistUrl, 40)
    ' A new link starts direct again: a dying link refuses its segments too
    ' (403), which put an admin stream on the page for good, where none of its
    ' segments came, until the stall reconnected (2026-10-18). See addTransfer.
    if m.viaPage then print logTime(); "[stream] new link: fetching segments directly again"
    m.viaPage = false
    m.top.newLink = m.top.newLink + 1
end sub

' ---- segments ---------------------------------------------------------------

' Segments download in the background, so the proxy can serve other requests
' meanwhile. The newest few start as soon as a playlist lists them, before the
' player asks: a live stream plays near its newest segment, so the player holds
' only a segment or two, and one slow download (the 1080p sources' servers
' sometimes take ~11 s over a 6 s segment) was enough to run it dry. A download
' that takes longer than 4 s gets a second copy running alongside, and whichever
' finishes first is served: those slow downloads look like a request stuck on
' the server, not a slow network.

' The newest few of a playlist's segments: start any not already downloading.
sub prefetch(segs as Object)
    first = segs.Count() - 3
    if first < 0 then first = 0
    for i = first to segs.Count() - 1
        u = segs[i]
        if m.dl[u] = invalid and m.served[u] = invalid and not m.passed.DoesExist(u) then startDownload(u)
    end for
end sub

function startDownload(u as String) as Object
    ' asked: when the player asked, if it had to wait; active: copies running.
    d = {url: u, xfers: [], started: CreateObject("roTimespan"), done: false, file: "", took: 0, waiters: [], asked: invalid, hedged: false, active: 0, retries: 0, retryIn: 0, since: invalid, pageFailed: false}
    m.dl[u] = d
    addTransfer(d)
    return d
end function

' Another copy of a segment's download, into its own file.
'
' Directly from the source's server, or once a direct download has been
' refused (403), through the page in the server's Chrome for the rest of the
' stream (viaPage): some servers tie each segment link to whoever fetched the
' playlist, and only the page fetches the playlist (golf, 2026-10-16: refused
' to the TV and to any other client, even one connecting as Chrome; loaded by
' the page). The page hands it over as base64 in ~0.5-1 s for a 2.5 MB, 5 s
' segment. Triggered by the refusal, not by the source, so any source that
' starts doing this is covered and the others never pay for it.
sub addTransfer(d as Object)
    m.fileSeq = m.fileSeq + 1
    path = "tmp:/seg" + m.fileSeq.ToStr() + ".bin"
    if m.viaPage then
        x = CreateObject("roUrlTransfer")
        x.SetMessagePort(m.port)
        x.SetUrl(m.driver + "/session/" + m.sid + "/execute/async")
        x.AddHeader("Content-Type", "application/json")
        x.RetainBodyOnError(true)
        x.SetRequest("POST")
        if x.AsyncPostFromString(FormatJson({script: segmentScript(), args: [d.url]})) then
            id = x.GetIdentity().ToStr()
            d.xfers.Push({x: x, path: path, id: id, page: true})
            d.active = d.active + 1
            m.xferOf[id] = d.url
        end if
        return
    end if
    x = CreateObject("roUrlTransfer")
    x.SetUrl(d.url)
    x.SetCertificatesFile("common:/certs/ca-bundle.crt")
    x.InitClientCertificates()
    ' As the embed page's own requests (its site as Referer and Origin):
    ' segments on the site's own servers (lb*.strmd.st, 2026-10-10 golf) were
    ' refused (403) without them. TikTok's CDN, where most segments are,
    ' doesn't mind either way.
    site = "https://" + hostOf(m.top.embedUrl)
    x.AddHeader("Referer", site + "/")
    x.AddHeader("Origin", site)
    x.SetMessagePort(m.port)
    if x.AsyncGetToFile(path) then
        id = x.GetIdentity().ToStr()
        d.xfers.Push({x: x, path: path, id: id})
        d.active = d.active + 1
        m.xferOf[id] = d.url
    end if
end sub

' A download finished (or failed).
sub onDownload(ev as Object)
    if ev.GetInt() <> 1 then return
    id = ev.GetSourceIdentity().ToStr()
    u = m.xferOf[id]
    if u = invalid then return
    m.xferOf.Delete(id)
    d = m.dl[u]
    if d <> invalid then d.active = d.active - 1
    mine = invalid
    if d <> invalid then
        for each t in d.xfers
            if t.id = id then mine = t
        end for
    end if
    if mine = invalid then return
    if d.done then
        ' The other copy won.
        DeleteFile(mine.path)
        return
    end if
    code = ev.GetResponseCode()
    if mine.page <> invalid and code = 200 then code = pageSegment(ev.GetString(), mine.path)
    ' Only the fake WebP header, no video (72 bytes): failed like an error.
    empty = code = 200 and tsStart(mine.path) < 0
    if empty then
        print logTime(); "[stream] segment empty ("; badHead(mine.path); ") "; tailOf(u)
        code = 204
    end if
    if code = 200 then
        if d.retries > 0 then print logTime(); "[stream] segment came on try "; d.retries + 1; " "; tailOf(u)
        m.anyGot = true
        m.lostRun = 0
        d.done = true
        d.file = mine.path
        d.took = d.started.TotalMilliseconds()
        for each t in d.xfers
            if t.id <> id then
                t.x.AsyncCancel()
                m.xferOf.Delete(t.id)
                DeleteFile(t.path)
            end if
        end for
        checkClock(u, mine.path)
        if m.copyOf <> "" and leaveOutCopy(u, m.copyOf) then
            noteReady()
            return
        end if
        if d.hedged then
            which = "first"
            if mine.id <> d.xfers[0].id then which = "second"
            print logTime(); "[stream] segment: the "; which; " copy won"
        end if
        if d.waiters.Count() > 0 and not mustWait(u) then serveSegment(u) else noteReady()
        return
    end if
    DeleteFile(mine.path)
    ' Not through the page either: that's no way to get this stream's
    ' segments, so straight from the server again, this one at once (and not
    ' back to the page for it, should that refuse it too).
    if mine.page <> invalid then
        d.pageFailed = true
        if m.viaPage then
            m.viaPage = false
            print logTime(); "[stream] segment didn't come through the page either (error "; code; "): fetching directly again"
        end if
        addTransfer(d)
        return
    end if
    ' Refused directly: through the page from now on (see addTransfer), this
    ' one at once.
    if code = 403 and not d.pageFailed then
        if not m.viaPage then
            m.viaPage = true
            print logTime(); "[stream] segments refused directly: fetching them through the page"
        end if
        addTransfer(d)
        return
    end if
    if d.active > 0 then return   ' another copy is still going
    ' Tries again a little later each time (0.5, 1, 2, 4 s): straight away, all
    ' three tries failed within a tenth of a second, on segments the CDN didn't
    ' have yet just after they were listed (2026-10-04); the player usually has
    ' ~12 s in hand, so there's time to wait for them.
    delays = [500, 1000, 2000, 4000]
    ' Refused both directly and through the page: gone, not late. 8 s of
    ' tries held the player at it, a spinner each time (admin, 2026-10-21, a
    ' refused segment every few); a quick end and it plays over the gap.
    if code = 403 and d.pageFailed then delays = [500, 1000]
    ' Empty: not tried again. It stays empty: 4 rounds over 16 s (1 and 2 s
    ' apart, the player asking again after each) all came empty, and the
    ' player, waiting 3.5 s a round, ran dry (2026-12-10 01:39:34).
    if code = 204 then delays = []
    if d.retries < delays.Count() then
        d.retryIn = delays[d.retries]
        d.retries = d.retries + 1
        d.since = CreateObject("roTimespan")
        print logTime(); "[stream] segment error "; code; ": trying again in "; d.retryIn; " ms"
        return
    end if
    print logTime(); "[stream] segment FAILED after "; d.started.TotalMilliseconds(); " ms (error "; code; ")"
    ' Refused, not just slow or missing: that won't change, so rather than
    ' three reconnects over ~3 minutes, give the stream up now.
    ' (Not when others come: a CDN refusing a segment every few gave up a
    ' stream that played, 2026-10-21, and fell back to its SD stream.)
    if code = 403 and not m.anyServed and not m.anyGot then
        m.refused = m.refused + 1
        if m.refused >= 2 then m.refusedOut = true
    end if
    if m.anyServed then
        m.top.lost = m.top.lost + 1
        ' Gone ones in a row add up like segments missed from the playlist
        ' (gap): the TV paused at the edge restarts at live rather than play
        ' the last seconds it had and then skip them.
        if m.lostRun = invalid or m.lostGen <> m.top.startedAgain then m.lostRun = 0
        m.lostGen = m.top.startedAgain
        if m.segDur[u] <> invalid then m.lostRun = m.lostRun + m.segDur[u]
        m.top.gap = m.lostRun
    end if
    for each sock in d.waiters
        respond(sock, "502 Bad Gateway", "text/plain", invalid)
        finish(sock)
    end for
    ' Not waited on any more: the ones after it count (see countServed).
    countServed(u, false)
    m.dl.Delete(u)
end sub

' A segment that's one already sent under another address, its clock stamped
' anew: Army-Navy's HD feed sent the same 4-5 segments round and round from
' 2026-12-12 18:23:50, the same sizes to the byte, each time "5 s on" by its
' clock, so checkClock never saw a repeat, and the TV showed the same 20 s
' again and again, pausing between, even on a fresh link. So the video itself
' is compared too: the size and three short runs from inside it (the clock
' sits in headers between them). As checkClock: the first time a new link
' lists video already here, it's that link's copy, not a repeat.
function sameVideo(u as String, path as String) as Boolean
    st = CreateObject("roFileSystem").Stat(path)
    if st = invalid or st.size = invalid or st.size < 100000 then return false
    size = st.size
    marks = ""
    for each f in [0.3, 0.5, 0.7]
        b = CreateObject("roByteArray")
        b.ReadFile(path, Int(size * f), 32)
        marks = marks + b.ToHexString() + "|"
    end for
    key = size.ToStr() + "|" + marks
    for each r in m.prints
        if r.k = key then
            if r.u <> u then m.copyOf = r.u
            if r.link <> m.top.newLink then
                r.u = u
                r.link = m.top.newLink
            else if r.u <> u then
                print logTime(); "[stream] same video as a segment already sent (size "; size; ")"
                noteRepeat(u)
                return true
            end if
            return false
        end if
    end for
    m.prints.Push({k: key, u: u, link: m.top.newLink})
    if m.prints.Count() > 30 then m.prints.Shift()
    return false
end function

' Where a segment's video ends, in 90 kHz ticks: its last frame's stamp and a
' frame more, read from its last packets (off: where its first one starts), or
' -1.
function segEnd(path as String, off as Integer, st as Double) as Double
    f = CreateObject("roFileSystem").Stat(path)
    if f = invalid or f.size = invalid then return -1
    n = Int((f.size - off) / 188)
    from = n - 1500
    if from < 0 then from = 0
    ts = CreateObject("roByteArray")
    ts.ReadFile(path, off + from * 188, (n - from) * 188)
    last = tsLastStamp(ts)
    if last < 0 then return -1
    ' (The 33-bit clock starting over inside it.)
    if last < st - 4294967296# then last = last + 8589934592#
    if last < st then return -1
    frame = 1500
    if m.fps > 0 then frame = 90000 / m.fps
    return last + frame
end function

' Whether the picture's own clock carries on from the segment before, logged
' when it doesn't. After the source stalls it sometimes comes back having
' skipped some of the game (6.7 s, 2026-10-15) with its numbering unbroken,
' and the player sat at the jump with the next segments in hand until it
' reconnected 20 s later (see PlayerScreen's onStuck). Marking the jump for the
' player (#EXT-X-DISCONTINUITY) was tried: the Roku's player went back to the
' top of the list and replayed it. Segments can finish out of order (two at
' once, or a second copy), so each is compared with its neighbors in the list
' (clockGap), and only a jump of more than a segment counts.
sub checkClock(u as String, path as String)
    m.copyOf = ""
    if sameVideo(u, path) then return
    head = CreateObject("roByteArray")
    head.ReadFile(path, 0, 2048 + 188 * 200)
    off = -1
    for i = 0 to 2048 - 377
        if i + 376 < head.Count() and head[i] = &h47 and head[i + 188] = &h47 and head[i + 376] = &h47 then
            off = i
            exit for
        end if
    end for
    if off < 0 then return
    ts = CreateObject("roByteArray")
    for i = off to head.Count() - 1
        ts.Push(head[i])
    end for
    st = tsFirstStamp(ts)
    if st < 0 then return
    d = m.segDur[u]
    if d = invalid then d = 0
    ' Downloaded again (the player started over on segments it had, or a
    ' second copy): checked. A different segment with the same picture is the
    ' source repeating itself, on the same link (a new one lists the same
    ' recent video at other addresses: that first one becomes the stamp, or
    ' the new link the repeats bring would hide every repeat after it).
    en = segEnd(path, off, st)
    for each r in m.stamps
        if r.st = st then
            if r.u <> u then m.copyOf = r.u
            if r.link <> m.top.newLink then
                r.u = u
                r.link = m.top.newLink
                ' Its place on the new link: the first new segment after it is
                ' compared with it (6 s missed across a link change went
                ' unseen, 2026-12-24 22:46:41).
                m.stampAt[segPlace(u).ToStr()] = {st: st, d: d, u: u, en: en}
            else if r.u <> u then
                noteRepeat(u)
            end if
            return
        end if
    end for
    ' Compared with its neighbors in the list, each pair once, when the second
    ' of them is here: by time, with segments finishing out of order, one 18 s
    ' hole read as 24, 21 and 18 s jumps (each newer one measured from the
    ' segment before the hole), added up past 20 s, and started the player
    ' again twice, 30 s apart, the second time with the hole long played
    ' over (2026-11-01 14:18:52 and 14:19:22).
    p = segPlace(u)
    if m.stampAt.Count() > 60 then m.stampAt = {}
    cur = {st: st, d: d, u: u, en: en}
    if en >= 0 and d > 0 and Abs((en - st) / 90000 - d) >= 0.5 then print logTime(); "[stream] "; tailOf(u); " lists "; d; " s, its clock runs "; Int((en - st) / 900) / 100; " s"
    m.stampAt[p.ToStr()] = cur
    before = stampBeside(p, -1)
    after = stampBeside(p, 1)
    if before <> invalid then clockGap(before, st, noteHole(before, cur))
    if after <> invalid then clockGap(cur, after.st, noteHole(cur, after))
    pred = invalid
    for each r in m.stamps
        if r.st < st and (pred = invalid or r.st > pred.st) then pred = r
    end for
    if pred = invalid and m.stamps.Count() > 0 and m.top.servedSecs > 30 then
        ' Earlier than every recent one: the first segments finishing out of
        ' order (so not in the first 30 s), unless it's well back (the
        ' source's clock starting over).
        low = m.stamps[0].st
        for each r in m.stamps
            if r.st < low then low = r.st
        end for
        if (low - st) / 90000 > 10 then
            print logTime(); "[stream] picture clock goes back at this segment"
        end if
    end if
    m.stamps.Push({st: st, d: d, u: u, link: m.top.newLink})
    if m.stamps.Count() > 6 then m.stamps.Shift()
end sub

' The nearest segment before (by -1) or after (by 1) this place whose clock is
' known, past any that repeat video already sent: those have no clock of their
' own here, and a jump across two of them went unseen (2026-12-23 21:08:07, the
' position leaping past everything counted as in hand). Invalid if the one
' beside it isn't here yet.
function stampBeside(place as Integer, by as Integer) as Object
    for i = 1 to 10
        r = m.stampAt[(place + by * i).ToStr()]
        if r = invalid then return invalid
        if r.rep <> true then return r
    end for
    return invalid
end function

' A new segment carrying video the source has already sent (its picture's clock
' the same as an earlier one's): from 23:00:24 on 2026-11-21 a fallback sent
' the same two segments, byte for byte, a pair every ~13 s. The player plays
' none of it, so it isn't in hand (countServed, noteReady: counted, it ran dry
' unpaused with "13.6 s in hand"). Each is a sign of trouble (a new link, if
' it's the server); tvRepeats within tvRepeatWindowMs and the stream itself
' is given up (PlayerScreen's onRepeating).
sub noteRepeat(u as String)
    p = appPlayer()
    if m.repeated.Count() > 100 then m.repeated = {}
    m.repeated[u] = true
    m.stampAt[segPlace(u).ToStr()] = {rep: true}
    now = m.jumpClock.TotalMilliseconds()
    recent = []
    for each t in m.repeats
        if now - t <= p.tvRepeatWindowMs then recent.Push(t)
    end for
    recent.Push(now)
    m.repeats = recent
    print logTime(); "[stream] this segment repeats video already sent ("; recent.Count(); " in "; Int(p.tvRepeatWindowMs / 1000); " s)"
    noteTrouble()
    if recent.Count() >= p.tvRepeats then
        m.repeats = []
        m.top.repeating = m.top.repeating + 1
    end if
end sub

' Segment u is video the player has had, or is about to, under another address
' (old): kept from it. Given both, one after the other, it shows the same
' seconds twice, and can take the second and then nothing more. The player has
' already read u's place in the list, so the place stays and stands for the
' segment after it instead, each later one moving up, and the last waits for
' the next new segment the source lists (giveOwed). To the player that's a
' segment slow to come, then video that carries straight on.
' False, and nothing changed, if u isn't in the list the player gets or a later
' one has gone to the player already: moved up now, that would play twice.
function leaveOutCopy(u as String, old as String) as Boolean
    if m.win = invalid or m.served.DoesExist(u) then return false
    had = m.served.DoesExist(old) or m.passed.DoesExist(old)
    places = []
    from = -1
    for each it in m.win.items
        slot = itemUrl(it)
        c = contentOf(slot)
        if c = old then had = true
        if c = u then from = places.Count()
        places.Push({slot: slot, c: c})
    end for
    if from < 0 or not had then return false
    for i = from + 1 to places.Count() - 1
        if places[i].c <> "" and m.served.DoesExist(places[i].c) then return false
    end for
    ' The requests waiting on each place go with the place, not the segment.
    for i = from to places.Count() - 1
        p = places[i]
        p.socks = []
        if p.c = "" then
            if m.owed.DoesExist(p.slot) then p.socks = m.owed[p.slot]
            m.owed.Delete(p.slot)
        else
            if m.dl[p.c] <> invalid then
                p.socks = m.dl[p.c].waiters
                m.dl[p.c].waiters = []
            end if
            m.pend.Delete(p.c)
        end if
    end for
    if m.standIn.Count() > 300 then m.standIn = {}
    for i = from to places.Count() - 1
        c = ""
        if i + 1 < places.Count() then c = places[i + 1].c
        m.standIn[places[i].slot] = c
    end for
    if m.passed.Count() > 300 then m.passed = {}
    m.passed[u] = true
    if m.dl[u] <> invalid then
        DeleteFile(m.dl[u].file)
        m.dl.Delete(u)
    end if
    print logTime(); "[stream] "; tailOf(u); " is the same video as "; tailOf(old); ": kept from the player, the next one goes in its place"
    for i = from to places.Count() - 1
        for each sock in places[i].socks
            if askSegment(sock, places[i].slot) then finish(sock)
        end for
    end for
    return true
end function

' The segment a listed one stands for: itself, unless a copy was left out at or
' before it (leaveOutCopy). "" while it has none yet.
function contentOf(slot as String) as String
    c = m.standIn[slot]
    if c = invalid then return slot
    return c
end function

' The first segment in the window with no video for it yet, or "".
function firstOwed(items as Object) as String
    if m.standIn.Count() = 0 then return ""
    for each it in items
        if contentOf(itemUrl(it)) = "" then return itemUrl(it)
    end for
    return ""
end function

' The next new segment (u) goes to the listed one that was waiting for it.
sub giveOwed(slot as String, u as String)
    m.standIn[slot] = u
    print logTime(); "[stream] "; tailOf(u); " goes in the place of "; tailOf(slot)
    socks = m.owed[slot]
    if socks = invalid then return
    m.owed.Delete(slot)
    for each sock in socks
        if askSegment(sock, slot) then finish(sock)
    end for
end sub

' Requests waiting on a place that's gone from the list (it started over):
' nothing will come for them.
sub dropOwed()
    if m.owed.Count() = 0 then return
    here = {}
    if m.win <> invalid then
        for each it in m.win.items
            here[itemUrl(it)] = true
        end for
    end if
    gone = []
    for each slot in m.owed
        if not here.DoesExist(slot) then gone.Push(slot)
    end for
    for each slot in gone
        for each sock in m.owed[slot]
            respond(sock, "502 Bad Gateway", "text/plain", invalid)
            finish(sock)
        end for
        m.owed.Delete(slot)
    end for
end sub

' A hole in the picture's clock between two segments next to each other in the
' list (a, b: {st, d, u}), a missed segment's or the source's clock skipping:
' the player's position jumps it, so it's counted as in hand with the segment
' after it (creditHole). Not counted, every hole played over left the count
' that much short: 12 s from three (3, 3 and 6 s) by 2026-12-06 14:23:24,
' when it said 0.8 s with ~13 s in the player, and paused and nudged it 8
' times in 20 s. Past 20 s it starts again at live (onJumped) and the count
' with it. But the player sometimes plays straight from one side to the other
' instead, its position never jumping (8 s holes, 2026-12-12 17:14:44 and
' 17:24:54), and the count read that much high: it ran dry with "8 s in
' hand". So each one counted is told to PlayerScreen (hole: where and how
' long), which takes it back out if the position goes through it.
function noteHole(a as Object, b as Object) as Boolean
    if a.u = invalid or b.u = invalid or a.d <= 0 then return false
    gap = (b.st - a.st) / 90000 - a.d
    ' Where the one before really ends, when it could be read: the list's
    ' length can be off.
    if a.en <> invalid and a.en >= 0 then gap = (b.st - a.en) / 90000
    ' Across a marked break the clock can be a new one, so a big difference
    ' says nothing about how much is missing: evened out whatever it is.
    if Abs(gap) > 20 and breakBetween(a.u, b.u) then return closeHole(a, b, gap, true)
    if gap <= -0.5 then
        ' The clock goes back: the video after it over the video before it.
        if gap < -20 then
            print logTime(); "[stream] picture clock goes back "; Int(-gap * 10) / 10; " s at "; tailOf(b.u); ": left"
            return false
        end if
        return closeHole(a, b, gap)
    end if
    if gap < 0.5 or gap > 20 then return false
    if closeHole(a, b, gap) then return true
    if m.holes.Count() > 100 then m.holes = {}
    m.holes[b.u] = {gap: gap, prev: a.u}
    ' Finished out of order: the one after the hole already counted.
    if m.counted[b.u] = m.acctGen then creditHole(b.u)
    return false
end function

' A hole the player hasn't reached yet (the segment after it not sent):
' closed. Every segment from that one on is sent with its clock moved back by
' the hole (shiftClock), so the player sees one unbroken stream and skips the
' missing seconds instead of freezing on them. A clock that goes back instead
' (gap below 0) is moved on the same way: left, the player raced through the
' video it covered twice, its position standing still, so the freeze spinner
' sat over moving video, and the count read that much high.
' A hole left open froze it for the hole and half a second more, then it
' jumped, and the freeze spinner showed late and came off late (3, 3, 6 and
' 9 s holes, 2026-12-13 17:09-17:24, ppv's playlist skipping segments it never
' listed). Nothing to count: there's no hole in what the player gets.
function closeHole(a as Object, b as Object, gap as Double, newClock = false as Boolean) as Boolean
    ' Not if it or any later one has gone already: the player would get the
    ' video after the hole twice over, once at the old clock and once moved
    ' back (2026-12-17 20:30:50: the segment before the hole came last, three
    ' after it went out unmoved, and the player sped through them under a
    ' spinner).
    place = segPlace(b.u)
    if m.servedMax >= place then return false
    for each s in m.shiftFrom
        if s.place = place then return true
    end for
    m.shiftFrom.Push({place: place, ticks: gap * 90000})
    where = tailOf(b.u) + " starts at " + (Int(b.st / 9000) / 10).ToStr() + " s, " + tailOf(a.u) + " at " + (Int(a.st / 9000) / 10).ToStr() + " s and lists " + a.d.ToStr() + " s"
    if newClock then
        print logTime(); "[stream] a new clock at this segment ("; Int(gap); " s off): carried on from the one before "; where
    else if gap > 0 then
        if m.skips.Count() > 50 then m.skips = {}
        m.skips[b.u] = {secs: gap, st: b.st, gen: -1}
        print logTime(); "[stream] a "; Int(gap * 10) / 10; " s hole before this segment: closed (the video after it sent that much earlier) "; where
    else
        print logTime(); "[stream] the clock goes back "; Int(-gap * 10) / 10; " s at this segment: evened out (the video from it on sent that much later) "; where
    end if
    return true
end function

' Segment u has gone to the player now running: if a hole was closed before it,
' PlayerScreen is told how much was left out and at what position the player
' gets there (skipped), to say so on screen. The position counts from the start
' of the first segment this player was given, by the clock as it's sent.
sub noteSkip(u as String)
    gen = m.top.startedAgain
    if m.baseGen <> gen then
        m.baseGen = gen
        m.base = invalid
        first = m.stampAt[segPlace(u).ToStr()]
        if first <> invalid and first.st <> invalid then m.base = first.st - shiftFor(u)
        return
    end if
    s = m.skips[u]
    if s = invalid or s.gen = gen or m.base = invalid then return
    s.gen = gen
    at = (s.st - shiftFor(u) - m.base) / 90000
    if at > 0 then m.top.skipped = {at: at, secs: s.secs}
end sub

' How far back segment u's clock is moved: the holes closed before it.
function shiftFor(u as String) as Double
    if m.shiftFrom.Count() = 0 then return 0
    place = segPlace(u)
    t = 0#
    for each s in m.shiftFrom
        if s.place <= place then t = t + s.ticks
    end for
    return t
end function

' The hole before segment u, counted as handed: only if the player now running
' asked for the segment before it too. A new start at live begins after the
' hole, so its position never jumps it.
sub creditHole(u as String)
    h = m.holes[u]
    if h = invalid then return
    m.holes.Delete(u)
    if m.counted[h.prev] <> m.acctGen and not m.pend.DoesExist(h.prev) then return
    print logTime(); "[stream] a "; Int(h.gap * 10) / 10; " s hole before this segment: counted as in hand"
    place = segPlace(u)
    for each e in m.held
        if e.o = place then
            e.d = e.d + h.gap
            e.hole = h.gap
            return
        end if
    end for
    ' Already handed: the hole is before that segment's own seconds.
    at = m.top.servedSecs
    if m.segDur[u] <> invalid then at = at - m.segDur[u]
    m.top.hole = {at: at, gap: h.gap}
    m.top.servedSecs = m.top.servedSecs + h.gap
end sub

' The picture's clock from one segment (a, {st, d}) to the next in the list
' (st): logged, and added up, when it skips more than a segment's length. A
' hole closed (noteHole) isn't added: the player never sees it to race over.
sub clockGap(a as Object, st as Double, closed = false as Boolean)
    gap = (st - a.st) / 90000 - a.d
    if gap > a.d + 0.5 then
        print logTime(); "[stream] picture clock jumps ahead "; Int(gap * 10) / 10; " s at this segment"
        noteTrouble()
        if closed then return
        ' Far enough that the player won't play over it: it raced through what
        ' it had, stuck, then asked again for segments it had played (an 80 s
        ' jump after an outage, 2026-10-17; a 25 s one, 2026-10-19, replayed
        ' segments too). See PlayerScreen's onJumped.
        ' Several smaller ones close together do the same: 5.5, 9, 10 and 6 s
        ' within 20 s raced, replayed and ran dry (black) like one 30 s jump
        ' (TNF, 2026-10-29). So they add up over 30 s.
        now = m.jumpClock.TotalSeconds()
        ' The same gap, already said from the playlist (missed segments).
        if m.gapSaidAt <> invalid and now - m.gapSaidAt < 30 then return
        recent = []
        total = 0
        for each j in m.jumps
            if now - j.at <= 30 then
                recent.Push(j)
                total = total + j.gap
            end if
        end for
        recent.Push({at: now, gap: gap})
        total = total + gap
        m.jumps = recent
        if total >= 20 then
            m.jumps = []
            m.top.jumpKind = "clock"
            m.top.jumped = total
        end if
    end if
end sub

' The page's answer for a segment (WebDriver's {"value": "..."}): written to
' path, 200; or the page's own status (403...), or 0.
function pageSegment(body as String, path as String) as Integer
    k = Instr(1, body, Chr(34) + "value" + Chr(34))
    if k = 0 then return 0
    q = Instr(k + 7, body, Chr(34))
    if q = 0 then return 0
    e = Instr(q + 1, body, Chr(34))
    if e = 0 then return 0
    v = Mid(body, q + 1, e - q - 1)
    if Left(v, 7) = "status " then return Mid(v, 8).ToInt()
    if Left(v, 6) = "error " or v = "" then return 0
    ba = CreateObject("roByteArray")
    ba.FromBase64String(v.Replace("\/", "/"))
    if ba.Count() = 0 then return 0
    ba.WriteFile(path)
    return 200
end function

' Send a downloaded segment to whoever asked for it, then forget it.
sub serveSegment(u as String)
    d = m.dl[u]
    ba = strippedSegment(d.file)
    if ba <> invalid then
        sh = shiftFor(u)
        if sh <> 0 then
            took = CreateObject("roTimespan")
            shiftClock(ba, sh)
            if m.shiftLogged < 3 then
                m.shiftLogged = m.shiftLogged + 1
                print logTime(); "[stream] clock moved back "; Int(sh / 9000) / 10; " s (less than 0: on) in "; took.TotalMilliseconds(); " ms"
            end if
        end if
    end if
    for each sock in d.waiters
        if ba = invalid then
            respond(sock, "502 Bad Gateway", "text/plain", invalid)
        else
            respond(sock, "200 OK", "video/mp2t", ba)
        end if
        finish(sock)
    end for
    if ba = invalid then
        print logTime(); "[stream] segment FAILED (not MPEG-TS): "; badHead(d.file); " after "; d.took; " ms, "; tailOf(u)
    else
        ' How long the download took, and whether it was ready when the player
        ' asked (prefetched) or the player waited for it.
        how = "ready"
        if d.asked <> invalid then how = "waited " + d.asked.TotalMilliseconds().ToStr() + " ms"
        print logTime(); "[stream] segment  "; ba.Count(); " bytes  "; d.took; " ms ("; how; ") "; tailOf(u)
        measure(u, ba)
    end if
    DeleteFile(d.file)
    m.dl.Delete(u)
    ' Counted only when it goes to the player now running: one asked for by the
    ' player from before a restart is dropped (pumpAll), and counting it made
    ' the TV think it had 4-8 s more in hand than it did, so it ran dry (black)
    ' instead of pausing (2026-10-29 21:19:53 and 22:18:44).
    current = d.waiters.Count() = 0
    for each sock in d.waiters
        ' (No generation: the list was cleared since; pumpAll doesn't drop it.)
        g = m.sockGen[sock.GetID().ToStr()]
        if g = invalid or g = m.top.startedAgain then current = true
    end for
    countServed(u, ba <> invalid and current)
    if ba <> invalid and current then noteSkip(u)
    m.served[u] = true
    if segPlace(u) > m.servedMax then m.servedMax = segPlace(u)
    m.anyServed = true
    if m.served.Count() > 60 then m.served = {}
    noteReady()
end sub

' readySecs: segments here, downloaded, past the newest the player has had,
' that it hasn't asked for. It asks for each as soon as it's listed while its
' buffer has room, so these staying put means its buffer is full; nothing here
' means the source is what it's waiting on (PlayerScreen's onDryCheck tells
' the two apart).
sub noteReady()
    top = -1
    for each u in m.served
        p = segPlace(u)
        if p > top then top = p
    end for
    secs = 0
    for each u in m.dl
        d = m.dl[u]
        if d.done and d.waiters.Count() = 0 and m.segDur[u] <> invalid and segPlace(u) > top and not m.repeated.DoesExist(u) then secs = secs + m.segDur[u]
    end for
    if secs <> m.top.readySecs then m.top.readySecs = secs
end sub

' servedSecs, what the player now running has been handed that it can play:
' a segment counts once, and only when every earlier one it asked for has come
' too. It asks for several at once, and one slow to come left it dry while the
' later ones, already counted, read as 8 s in hand (2026-10-29 21:54:09 and
' 22:27:28, temporary in-hand log); one asked for again counted twice.
sub countServed(u as String, ok as Boolean)
    syncCount()
    if ok and m.segDur[u] <> invalid and m.counted[u] <> m.acctGen and not m.repeated.DoesExist(u) then
        if m.counted.Count() > 200 then m.counted = {}
        m.counted[u] = m.acctGen
        m.held.Push({o: segPlace(u), d: m.segDur[u]})
        creditHole(u)
    end if
    m.pend.Delete(u)
    first = invalid
    for each k in m.pend
        if first = invalid or m.pend[k] < first then first = m.pend[k]
    end for
    keep = []
    for each h in m.held
        if first = invalid or h.o < first then
            ' (The hole comes before the segment's own seconds.)
            if h.hole <> invalid then m.top.hole = {at: m.top.servedSecs, gap: h.hole}
            m.top.servedSecs = m.top.servedSecs + h.d
        else
            keep.Push(h)
        end if
    end for
    m.held = keep
end sub

' A new start of the player (restartAtLive): what the old one was owed is gone.
sub syncCount()
    if m.acctGen = m.top.startedAgain then return
    m.acctGen = m.top.startedAgain
    m.pend = {}
    m.held = []
end sub

function segPlace(u as String) as Integer
    if m.segOrder.DoesExist(u) then return m.segOrder[u]
    return m.orderNext
end function

' The player asked for a segment: serve it now if it's here, else when it is.
' True if the request was answered (so the connection can close).
function askSegment(sock as Object, slot as String) as Boolean
    u = contentOf(slot)
    if u = "" then
        ' Nothing to give it yet: answered when there is (giveOwed).
        if m.segAskedAt = invalid then m.segAskedAt = CreateObject("roTimespan")
        m.segAskedAt.Mark()
        if not m.owed.DoesExist(slot) then m.owed[slot] = []
        m.owed[slot].Push(sock)
        return false
    end if
    ' A replay in the making: after running dry the player starts again ~3
    ' segments from the end of the list, and with the source stalled those are
    ' ones it has played (~20 s again, 2026-10-17 and -18). Logged, to see when.
    if m.served.DoesExist(u) then print logTime(); "[stream] the player asked again for a segment it had: "; tailOf(u)
    m.segAsked = u
    if m.segAskedAt = invalid then m.segAskedAt = CreateObject("roTimespan")
    m.segAskedAt.Mark()
    m.quietLogged = false
    syncCount()
    g = m.sockGen[sock.GetID().ToStr()]
    if (g = invalid or g = m.top.startedAgain) and m.counted[u] <> m.acctGen then m.pend[u] = segPlace(u)
    d = m.dl[u]
    if d = invalid then d = startDownload(u)
    if d.done and not mustWait(u) then
        d.waiters.Push(sock)
        serveSegment(u)
        return true
    end if
    d.asked = CreateObject("roTimespan")
    d.waiters.Push(sock)
    return false
end function

' The list came back with segments missing: the first one after the hole
' (item) is fetched now, and no later one goes to the player before it and the
' one before the hole are here, so the hole can be closed (closeHole can't once
' a later one has gone). Prefetching only the newest 3 of 4 new ones, that
' first one was asked for last, came last, 1 s after the others had gone, and
' the player froze 3.5 s at the hole with 20 s in hand (2026-12-25 22:18:36).
sub holdFor(had as Object, item as Object)
    if had.Count() = 0 then return
    u = itemUrl(item)
    m.hold = {before: contentOf(itemUrl(had[had.Count() - 1])), after: u, since: invalid}
    if m.dl[u] = invalid and m.served[u] = invalid then startDownload(u)
end sub

' Whether segment u, here, waits for the ones around a hole before it. For 3 s
' at most: a player left waiting longer could run dry, worse than the freeze.
function mustWait(u as String) as Boolean
    return waitsForHole(u) or waitsItsTurn(u)
end function

' Asked for several at once, the player gets them in order: whether one is a
' copy of the one before isn't known until it's here, and with a later one gone
' it can't be left out any more (leaveOutCopy). It plays them in order anyway,
' so this costs it nothing. For 1 s at most, in case the earlier one is slow.
function waitsItsTurn(u as String) as Boolean
    d = m.dl[u]
    if d = invalid or not d.done then return false
    if d.turn <> invalid and d.turn.TotalMilliseconds() >= 1000 then return false
    for each k in m.dl
        if not m.dl[k].done and m.dl[k].waiters.Count() > 0 and segPlace(k) < segPlace(u) then
            if d.turn = invalid then d.turn = CreateObject("roTimespan")
            return true
        end if
    end for
    return false
end function

function waitsForHole(u as String) as Boolean
    h = m.hold
    if h = invalid or segPlace(u) < segPlace(h.after) then return false
    if h.since <> invalid and h.since.TotalMilliseconds() >= 3000 then return false
    for each k in [h.before, h.after]
        ' (Not in the list of downloads: gone to the player, or given up on.)
        if m.dl[k] <> invalid and not m.dl[k].done then
            if h.since = invalid then h.since = CreateObject("roTimespan")
            return true
        end if
    end for
    return false
end function

' Every turn of the loop: the segments that waited, once they needn't, in order.
sub checkHold()
    h = m.hold
    if h <> invalid and h.since <> invalid and not waitsForHole(h.after) then
        print logTime(); "[stream] later segments held "; h.since.TotalMilliseconds(); " ms for the one after the hole"
        m.hold = invalid
    end if
    while true
        u = invalid
        for each k in m.dl
            d = m.dl[k]
            if d.done and d.waiters.Count() > 0 and not mustWait(k) then
                if u = invalid or segPlace(k) < segPlace(u) then u = k
            end if
        end for
        if u = invalid then return
        serveSegment(u)
    end while
end sub

' Every turn of the loop: start the retries that are due (see onDownload).
sub checkRetries()
    for each u in m.dl
        d = m.dl[u]
        if d.since <> invalid and d.since.TotalMilliseconds() >= d.retryIn then
            d.since = invalid
            ' (no second copy of a retry: the time it's run counts from the first try)
            d.hedged = true
            addTransfer(d)
        end if
    end for
end sub

' Every half second: second copies for slow downloads, and cleanup.
sub tick()
    ' A request still being answered (a slow segment, a playlist on its way)
    ' isn't the player going quiet.
    if playerWaiting() then m.top.asks = m.top.asks + 1
    dropOwed()
    stale = []
    for each u in m.dl
        d = m.dl[u]
        ' (Not through the page: its Chrome runs one script at a time, so a
        ' second copy would only queue behind the first.)
        if not d.done and not d.hedged and not m.viaPage and d.active > 0 and d.started.TotalMilliseconds() > m.stuckMs then
            d.hedged = true
            print logTime(); "[stream] segment slow after "; d.started.TotalMilliseconds(); " ms: starting a second copy"
            addTransfer(d)
            noteCrawl()
        end if
        ' Prefetched but never asked for (the player moved on): drop it.
        if d.done and d.waiters.Count() = 0 and d.started.TotalSeconds() > 90 then stale.Push(u)
    end for
    for each u in stale
        DeleteFile(m.dl[u].file)
        m.dl.Delete(u)
    end for
end sub

' The player has a request in that isn't answered yet.
function playerWaiting() as Boolean
    if m.plWaiters.Count() > 0 or m.out.Count() > 0 or m.owed.Count() > 0 then return true
    for each u in m.dl
        if m.dl[u].waiters.Count() > 0 then return true
    end for
    return false
end function

' What a segment that isn't MPEG-TS holds: its size and first bytes (hex, and
' as text when they read as text).
function badHead(path as String) as String
    st = CreateObject("roFileSystem").Stat(path)
    if st = invalid or st.size = invalid then return "no file"
    size = st.size
    head = CreateObject("roByteArray")
    head.ReadFile(path, 0, 48)
    txt = ""
    for each b in head
        if b >= 32 and b < 127 then txt = txt + Chr(b) else txt = txt + "."
    end for
    return size.ToStr() + " bytes, " + head.ToHexString() + " (" + txt + ")"
end function

' A segment's place in the list, to tell segments apart in the log (their
' links' ends repeat).
function tailOf(u as String) as String
    return "#" + segPlace(u).ToStr()
end function

' Where the MPEG-TS starts in a downloaded segment (past its fake WebP
' header), or -1 if it holds none.
function tsStart(path as String) as Integer
    head = CreateObject("roByteArray")
    head.ReadFile(path, 0, 2048)
    for i = 0 to head.Count() - 377
        if head[i] = &h47 and head[i + 188] = &h47 and head[i + 376] = &h47 then return i
    end for
    return -1
end function

' A downloaded segment minus its fake WebP header: plain MPEG-TS.
function strippedSegment(path as String) as Dynamic
    size = CreateObject("roFileSystem").Stat(path).size
    if size = invalid then return invalid
    off = tsStart(path)
    if off < 0 then return invalid
    ba = CreateObject("roByteArray")
    ba.ReadFile(path, off, size - off)
    return ba
end function

sub cancelDownloads()
    for each u in m.dl
        for each t in m.dl[u].xfers
            t.x.AsyncCancel()
            DeleteFile(t.path)
        end for
        for each sock in m.dl[u].waiters
            sock.Close()
        end for
    end for
    for each slot in m.owed
        for each sock in m.owed[slot]
            sock.Close()
        end for
    end for
    m.owed = {}
    m.dl = {}
    m.xferOf = {}
end sub

' ---- local HTTP server --------------------------------------------------------

sub serve()
    ' The first free port from a small range: the previous stream's server can
    ' still be finishing a request on its port when the next stream starts, and
    ' sharing one port would hand the player the old stream.
    srv = invalid
    for portNum = 8888 to 8911
        addr = CreateObject("roSocketAddress")
        addr.SetPort(portNum)
        s = CreateObject("roStreamSocket")
        s.SetReuseAddr(true)
        if s.SetAddress(addr) and s.Listen(8) then
            srv = s
            exit for
        end if
        s.Close()
    end for
    if srv = invalid then
        fail("Couldn't start the local stream server.")
        return
    end if
    srv.SetMessagePort(m.port)
    srv.NotifyReadable(true)
    print logTime(); "[stream] serving on port "; portNum; " (source server "; hostOf(m.playlistUrl); ")"
    m.top.streamUrl = "http://127.0.0.1:" + portNum.ToStr() + "/live.m3u8"
    conns = {}
    m.out = {}
    tickAt = CreateObject("roTimespan")
    while true
        ' Briefly while answers are still going out (see pumpAll).
        timeout = 500
        if m.out.Count() > 0 then timeout = 5
        ev = wait(timeout, m.port)
        if m.refusedOut then exit while
        if m.out.Count() > 0 then pumpAll()
        checkPlaylist()
        checkRetries()
        if ev = invalid then
            if tickAt.TotalMilliseconds() >= 500 then
                tickAt.Mark()
                tick()
            end if
        else if type(ev) = "roSGNodeEvent" and ev.getField() = "quit" then
            exit while
        else if type(ev) = "roSGNodeEvent" and ev.getField() = "result" then
            onMinted(ev.getData())
        else if type(ev) = "roUrlEvent" then
            if m.plFetch <> invalid and ev.GetSourceIdentity().ToStr() = m.plFetch.id then onPlaylistEvent(ev) else onDownload(ev)
        else if type(ev) = "roSocketEvent" then
            id = ev.getSocketID()
            if id = srv.GetID() then
                if srv.IsReadable() then
                    c = srv.Accept()
                    if c <> invalid then
                        c.SetMessagePort(m.port)
                        c.NotifyReadable(true)
                        conns[c.GetID().ToStr()] = {sock: c, buf: ""}
                        ' Which start of the player asked (see pumpAll).
                        if m.sockGen.Count() > 200 then m.sockGen = {}
                        m.sockGen[c.GetID().ToStr()] = m.top.startedAgain
                    end if
                end if
            else
                k = id.ToStr()
                cn = conns[k]
                if cn <> invalid and cn.sock.IsReadable() then
                    s = cn.sock.ReceiveStr(8192)
                    if s = "" then
                        cn.sock.Close()
                        conns.Delete(k)
                    else
                        cn.buf = cn.buf + s
                        if Instr(1, cn.buf, Chr(13) + Chr(10) + Chr(13) + Chr(10)) > 0 then
                            ' A segment that's still downloading is answered later
                            ' (onDownload), which also closes the connection.
                            cn.sock.NotifyReadable(false)
                            if handle(cn.sock, cn.buf) then finish(cn.sock)
                            conns.Delete(k)
                        end if
                    end if
                end if
            end if
        end if
        checkHold()
    end while
    for each k in conns
        conns[k].sock.Close()
    end for
    for each k in m.out
        m.out[k].sock.Close()
    end for
    if m.plFetch <> invalid then m.plFetch.x.AsyncCancel()
    for each w in m.plWaiters
        w.sock.Close()
    end for
    cancelDownloads()
    srv.Close()
    ' A new link still being found: stop it, or close its session if it's done.
    if m.minter <> invalid then
        m.minter.quit = true
        r = m.minter.result
        if r <> invalid and r.sid <> invalid then closeSession(m.driver, r.sid)
    end if
    if m.refusedOut then fail("refused: The stream's server refused it.")
end sub

' True if the request was answered; a segment still downloading is answered
' when it arrives.
function handle(sock as Object, req as String) as Boolean
    m.top.asks = m.top.asks + 1
    path = req.Split(" ")[1]
    esc = CreateObject("roUrlTransfer")
    t = CreateObject("roTimespan")
    if path = "/live.m3u8" then
        return askPlaylist(sock)
    else if Left(path, 6) = "/pl?u=" then
        text = playlist(esc.Unescape(Mid(path, 7)))
        if text = invalid then
            respond(sock, "502 Bad Gateway", "text/plain", invalid)
        else
            ba = CreateObject("roByteArray")
            ba.FromAsciiString(text)
            respond(sock, "200 OK", "application/vnd.apple.mpegurl", ba)
        end if
        print logTime(); "[stream] playlist "; t.TotalMilliseconds(); " ms"
    else if Left(path, 7) = "/seg?u=" then
        return askSegment(sock, esc.Unescape(Mid(path, 8)))
    else
        respond(sock, "404 Not Found", "text/plain", invalid)
    end if
    return true
end function

' What's playing, for the player to show and remember. Bitrate from the last
' few segments' sizes over their lengths; resolution and frame rate read from
' the first few segments' video (tsinfo.brs), keeping the highest frame rate
' seen. Nothing extra is downloaded.
sub measure(u as String, ba as Object)
    d = m.segDur[u]
    if d = invalid or d <= 0 then return
    m.top.segSecs = d
    m.bitrates.Push(ba.Count() * 8 / d)
    if m.bitrates.Count() > 5 then m.bitrates.Shift()
    total = 0
    for each b in m.bitrates
        total = total + b
    end for
    if m.measured < 3 then
        m.measured = m.measured + 1
        took = CreateObject("roTimespan")
        info = tsVideoInfo(ba)
        if info.height > 0 then m.height = info.height
        if info.fps > m.fps then m.fps = info.fps
        print logTime(); "[stream] video "; info.width; "x"; info.height; " @ "; info.fps; " fps (read in "; took.TotalMilliseconds(); " ms)"
    end if
    m.top.quality = {height: m.height, fps: m.fps, mbps: total / m.bitrates.Count() / 1000000}
end sub

sub respond(sock as Object, status as String, ctype as String, payload as Dynamic)
    n = 0
    if payload <> invalid then n = payload.Count()
    crlf = Chr(13) + Chr(10)
    head = CreateObject("roByteArray")
    head.FromAsciiString("HTTP/1.1 " + status + crlf + "Content-Type: " + ctype + crlf + "Content-Length: " + n.ToStr() + crlf + "Connection: close" + crlf + crlf)
    parts = [head]
    if payload <> invalid then parts.Push(payload)
    k = sock.GetID().ToStr()
    o = {sock: sock, parts: parts, pi: 0, off: 0, close: false, since: CreateObject("roTimespan"), gen: m.sockGen[k]}
    if pump(o) then return
    m.out[k] = o
end sub

' Answers go out as fast as each connection takes them, without holding up the
' rest: sent until the socket is full, the remainder kept (m.out) and sent as it
' drains (pumpAll, every turn of serve()'s loop). Sending in one go waited up to
' 10 s on a player that had stopped reading, and the whole proxy with it: after
' a dry spell the restarted player's first segment sat unread, nothing else was
' answered (not even the proxy's own playlist fetch), and the stall reconnected
' (2026-10-18). True once it's all out, or the connection is gone.
function pump(o as Object) as Boolean
    while o.pi < o.parts.Count()
        ba = o.parts[o.pi]
        total = ba.Count()
        while o.off < total
            chunk = total - o.off
            if chunk > 65536 then chunk = 65536
            n = o.sock.Send(ba, o.off, chunk)
            if n > 0 then
                o.off = o.off + n
                o.since.Mark()
            else
                return not o.sock.IsConnected()
            end if
        end while
        o.pi = o.pi + 1
        o.off = 0
    end while
    return true
end function

' Close a connection once its answer is out (now, if it already is).
sub finish(sock as Object)
    o = m.out[sock.GetID().ToStr()]
    if o = invalid then sock.Close() else o.close = true
end sub

' The rest of every answer still going out. One from before the player was
' started again (it has stopped reading; see restartAtLive), or that has taken
' nothing for 15 s, is dropped.
sub pumpAll()
    gone = []
    for each k in m.out
        o = m.out[k]
        if o.gen <> invalid and o.gen <> m.top.startedAgain then
            print logTime(); "[stream] dropped an answer to the player from before it started again"
            gone.Push(k)
        else if o.since.TotalSeconds() >= 15 then
            print logTime(); "[stream] dropped an answer the player stopped taking"
            gone.Push(k)
        else if pump(o) then
            gone.Push(k)
        end if
    end for
    for each k in gone
        o = m.out[k]
        m.out.Delete(k)
        if o.close then o.sock.Close()
    end for
end sub
