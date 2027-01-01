sub init()
    t = theme()
    m.video = m.top.findNode("video")
    m.holdCover = m.top.findNode("holdCover")
    m.backdrop = m.top.findNode("backdrop")
    m.backdrop.observeField("loadStatus", "onBackdropLoad")
    m.status = m.top.findNode("status")
    m.canRetry = false
    m.status.font = bodyFont(32)
    m.status.color = t.textDim
    m.top.findNode("barBg").color = overlayColor()
    m.video.observeField("state", "onVideoState")
    ' Our spinner stands in for the player's own buffering indicators.
    m.video.bufferingBarVisibilityAuto = false
    m.video.retrievingBarVisibilityAuto = false
    m.stall = m.top.findNode("stall")
    m.stall.observeField("fire", "onStall")
    m.stuck = m.top.findNode("stuck")
    m.stuck.observeField("fire", "onStuck")
    m.skipAfterStart = false
    m.restarted = false
    m.afterRestart = false
    m.spellPos = invalid
    m.replayCheck = m.top.createChild("Timer")
    m.replayCheck.duration = 1
    m.replayCheck.observeField("fire", "onReplayCheck")
    ' The picture not moving while the player says it's playing (see onStill).
    m.stillDim = false
    m.crawlHeld = false
    ' The spinner goes up and down with the picture itself: its position as
    ' each step comes (read on a 1 s check, the spinner went up 1-2 s into a
    ' freeze and stayed up to 1.5 s over a moving picture). The player steps
    ' it every 0.5 s whatever notificationInterval says (0.1 was taken and
    ' ignored, 2026-12-12), so that's as soon as either can be known.
    m.video.observeField("position", "onPosition")
    ' When a freeze's spinner last came down (see onStill).
    m.freezeOff = invalid
    m.moved = CreateObject("roTimespan")
    m.stillLogged = false
    m.stillTimer = m.top.createChild("Timer")
    m.stillTimer.duration = 0.1
    m.stillTimer.repeat = true
    m.stillTimer.observeField("fire", "onStill")
    m.stillTimer.control = "start"
    m.stillPos = -1
    ' Pausing just before it runs dry (see onDryCheck).
    m.dryDim = m.top.findNode("dryDim")
    ' Black over a frozen picture, as dark as on phone/desktop.
    alpha = Int(appPlayer().freezeDimPercent * 255 / 100 + 0.5)
    m.dimColor = "0x000000" + Right("0" + StrI(alpha, 16), 2)
    m.dryDim.color = m.dimColor
    m.dryPaused = false
    ' What it had been handed when played on to make it ask (see onDryCheck).
    m.nudgeServed = invalid
    m.jamSince = invalid
    m.nudgeMisses = 0
    m.nudgeRestart = invalid
    m.dryStill = CreateObject("roTimespan")
    ' When the player last asked StreamTask for anything (see checkQuiet).
    m.asksSeen = -1
    m.quietSince = CreateObject("roTimespan")
    m.keptPicture = false
    m.served0 = 0
    m.holeOwed = 0
    ' The stream site's pages don't answer (see onError).
    m.siteDown = false
    ' The player stopped a moment after the poster's up (see startOver).
    m.swapTimer = m.top.createChild("Timer")
    m.swapTimer.duration = 0.2
    m.swapTimer.observeField("fire", "onSwap")
    m.swapUrl = ""
    m.swapTrim = false
    ' Filling to the cushion before it first plays (see onVideoState).
    m.startFill = false
    m.fillMuted = false
    m.fillAll = false
    m.dryCheck = m.top.createChild("Timer")
    m.dryCheck.duration = 0.5
    m.dryCheck.repeat = true
    m.dryCheck.observeField("fire", "onDryCheck")
    m.dryCheck.control = "start"
    m.lostTimer = m.top.createChild("Timer")
    m.lostTimer.duration = 2
    m.lostTimer.observeField("fire", "onLostTimer")
    m.outageTimer = m.top.createChild("Timer")
    m.outageTimer.duration = appPlayer().outageRetrySecs
    m.outageTimer.observeField("fire", "onOutageTimer")
    m.servedAtBuffering = 0
    m.retry = m.top.findNode("retry")
    m.retry.observeField("fire", "onRetry")

    m.bar = m.top.findNode("bar")
    m.barTitle = mkLabel(m.bar, "", condensed("SemiBold", 48), t.text, 96, 26, 1728, 60)
    m.barQuality = mkLabel(m.bar, "", bodyFont(28), t.textDim, 96, 88, 1728, 40)
    ' How many are watching, at the bar's right as the lists show it: asked for
    ' afresh when a game opens and every viewersRefreshMs (shared/app_data.json),
    ' so it's never the count from when the stream started (see refreshViewers).
    ' The game's badges at its left (see showBarLogos), where the title starts
    ' without them.
    m.barLogos = m.bar.createChild("Group")
    m.barLeft = 96
    m.shownViewers = invalid
    m.barViewers = mkLabel(m.bar, "", condensed("SemiBold", 44), t.text, 0, 47, 0, 60)
    m.barEye = mkPoster(m.bar, "pkg:/images/icons/visibility.png", 0, 0, 36, 36, t.outline)
    m.barEye.visible = false
    m.viewersFor = ""
    m.viewersApi = invalid
    m.viewersTimer = m.top.createChild("Timer")
    m.viewersTimer.duration = appPlayer().viewersRefreshMs / 1000
    m.viewersTimer.repeat = true
    m.viewersTimer.observeField("fire", "refreshViewers")
    m.viewersTimer.control = "start"
    m.barTimer = m.top.findNode("barTimer")
    m.barTimer.observeField("fire", "onBarTimer")
    ' The bar is up from the start until the first quality reading and the
    ' picture both, so what's playing gets seen; then it goes after the usual
    ' few seconds. (The TV reads the quality off the first segment, ~1 s in,
    ' while the start fill keeps the poster up 10-20 s more: the bar went
    ' halfway through the load, 2026-11-08.)
    m.holdBar = true
    m.qualityKnown = false

    ' Ours whenever there's something to wait for: starting, reconnecting (with
    ' the status under it) and buffering.
    ' In the true centre whether or not there's text; the text goes under it.
    m.spinner = mkSpinner(m.top, 960, 540)
    ' Inside it while filling at the start, how far along (see fillFirst).
    m.fillPct = mkLabel(m.top, "", condensed("SemiBold", 24), t.text, 924, 504, 72, 72, "center")
    m.fillPct.visible = false
    m.pctTimer = m.top.createChild("Timer")
    m.pctTimer.duration = 0.1
    m.pctTimer.repeat = true
    m.pctTimer.observeField("fire", "onPctTick")
    m.pctShown = 0
    m.pctTarget = 0
    m.pctBase = invalid
    m.fillFinishing = false
    hideStatus()

    m.restarts = 0
    ' How long to hold the picture once it's ready (see onHoldBack): none at
    ' the start; each stall mid-game a little more (rampUp).
    m.holdBack = 0
    m.ramp = 4
    m.banked = 0
    m.seeking = false
    m.holdPending = false
    m.holding = false
    m.uncover = false
    m.holdTimerBack = m.top.createChild("Timer")
    m.holdTimerBack.observeField("fire", "onHoldBack")

    ' The streams row (this game's other streams, recent games), its pill, and
    ' the note after falling back. See the phone app's streams_row.dart.
    m.row = m.top.createChild("Group")
    m.row.id = "row"
    m.pill = m.top.createChild("Group")
    m.pill.id = "pill"
    m.note = m.top.createChild("Group")
    m.note.id = "note"
    ' "Skipped 8 s", in the corner (showSkip), and the skips the player has
    ' still to reach.
    m.skipNote = m.top.createChild("Group")
    m.skipNote.id = "skipNote"
    m.skips = []
    m.cutSecs = 0
    m.sought = invalid
    m.skipTimer = m.top.createChild("Timer")
    m.skipTimer.duration = appPlayer().tvSkipNoteMs / 1000
    m.skipTimer.observeField("fire", "onSkipTimer")
    ' The bar, pill, note and row fade (setShown), as on the phone and desktop.
    for each n in [m.bar, m.pill, m.note, m.row, m.skipNote]
        n.addField("shown", "boolean", false)
        n.visible = false
        n.opacity = 0
    end for
    m.noteTimer = m.top.createChild("Timer")
    m.noteTimer.duration = appPlayer().switchedNoteMs / 1000
    m.noteTimer.observeField("fire", "onNoteTimer")
    m.rowOpen = false
    m.rowCards = []
    m.rowSplit = 0
    m.rowFocus = -1
    renderPill()
    m.tried = {}
    m.trying = ""
    m.fallbackFrom = ""
    ' Watching for the stream picked to come back after a fallback (see
    ' startBackWatch).
    m.picked = invalid
    m.backTask = invalid
    m.backOk = 0
    m.backReady = false
    m.backOffered = false
    m.backNote = false
    m.backSticky = false
    m.backDismissed = false
    ' The stream fallen back to stalled too: an outage they shared, not the
    ' one picked going (see onBackResult).
    m.sharedOutage = false
    ' Stalled or failing, so whether the game has ended is checked with each
    ' refresh of the lists (see showEnded); matchGone is the last one's answer.
    m.checkEnded = false
    m.matchGone = false
    m.backTimer = m.top.createChild("Timer")
    m.backTimer.duration = appPlayer().tvBackCheckMs / 1000
    m.backTimer.observeField("fire", "onBackTimer")
end sub

' First open: what to play and what else this game has.
sub onParams()
    p = m.top.params
    m.stream = p.stream
    if m.stream = invalid then m.stream = {embedUrl: p.embedUrl, source: "", streamNo: 0, hd: true, language: ""}
    m.match = p.match
    if m.match = invalid then m.match = {id: "", title: p.title, category: "", date: 0}
    m.streams = p.streams
    if m.streams = invalid then m.streams = [m.stream]
    m.tried[m.stream.embedUrl] = true
    m.picked = m.stream
    checkCurrent()
    start()
end sub

sub start()
    driver = getDriver()
    if driver = "" then
        showFinal("No stream server is set up yet." + Chr(10) + "Open Settings on the home screen to find one.")
        return
    end if
    if m.trying <> "" then
        showWorking(m.fallbackFrom + Chr(10) + m.trying)
    else
        showWorking("Starting...")
    end if
    m.barTitle.text = m.match.title
    m.barQuality.text = barLine("")
    if m.viewersFor <> m.match.id then
        m.viewersFor = m.match.id
        m.shownViewers = m.match.viewers
        showBarLogos()
        refreshViewers()
    end if
    m.backdrop.uri = backdropUrl(m.match)
    ' Reconnecting, the frozen picture stays until the new link's ready
    ' (onStreamUrl): over it, the poster hid the game from the start.
    if not m.keptPicture then showBackdrop()
    m.recorded = false
    m.spellPos = invalid
    m.replayCheck.control = "stop"
    if m.holdBack > 0 then pendHold()
    if m.holdBar then
        setShown(m.bar, true)
        setShown(m.pill, hasRow())
    end if
    m.startFill = true
    muteForFill()
    m.task = CreateObject("roSGNode", "StreamTask")
    m.task.embedUrl = m.stream.embedUrl
    m.task.driver = driver
    m.task.observeField("status", "onStatus")
    m.task.observeField("error", "onError")
    m.task.observeField("streamUrl", "onStreamUrl")
    m.task.observeField("quality", "onQuality")
    m.task.observeField("jumped", "onJumped")
    m.task.observeField("gap", "onGap")
    m.task.observeField("lost", "onLost")
    m.task.observeField("newLink", "onNewLink")
    m.task.observeField("repeating", "onRepeating")
    m.task.observeField("cdnCrawl", "onCdnCrawl")
    m.task.observeField("hole", "onHole")
    m.task.observeField("skipped", "onSkipped")
    m.task.siteWasDown = m.siteDown
    m.task.control = "run"
end sub

sub onStatus()
    ' While falling back, the spinner says what stopped and what's next; while
    ' the site's down, that it is.
    if m.spinner.visible and m.trying = "" and not m.siteDown then m.status.text = m.task.status
end sub

sub refreshViewers()
    if m.match.id = "" or m.viewersApi <> invalid then return
    m.viewersApi = CreateObject("roSGNode", "ApiTask")
    m.viewersApi.addFields({matchId: m.match.id})
    m.viewersApi.requests = {v: backendUrl("viewers", m.match.id)}
    m.viewersApi.observeField("results", "onViewers")
    m.viewersApi.control = "run"
end sub

' A failed ask (or a backend that doesn't count) keeps what's shown.
sub onViewers()
    asked = m.viewersApi.matchId
    text = m.viewersApi.results.v
    m.viewersApi = invalid
    if asked <> m.match.id then
        refreshViewers()
        return
    end if
    if text <> invalid and text <> "" then showViewers(Val(text))
end sub

' The game's badges at the bar's left, overlapped as on the recents cards (its
' poster in a disc for a game without two teams); the title and its line move
' over for them.
sub showBarLogos()
    while m.barLogos.getChildCount() > 0
        m.barLogos.removeChildIndex(0)
    end while
    ' As big beside the two lines as on the phone (32 px by 19 px text).
    size = 80
    teams = orderedTeams(m.match)
    n = 1
    if teams <> invalid then n = 2
    for i = 0 to n - 1
        b = m.barLogos.createChild("TeamBadge")
        b.translation = [96 + i * 60, 37]
        b.fallback = sportIcon(m.match.category)
        if teams <> invalid then
            if teams[i].badge <> invalid then b.badge = teams[i].badge
        else
            b.cover = posterUrl(m.match)
        end if
        b.size = size
    end for
    m.barLeft = 96 + 60 * (n - 1) + size + 24
    m.barTitle.translation = [m.barLeft, 26]
    m.barQuality.translation = [m.barLeft, 88]
    m.barQuality.width = 1824 - m.barLeft
    showViewers(m.shownViewers)
end sub

' The count and its eye at the bar's right, the title making room; nothing
' for invalid.
sub showViewers(n as Dynamic)
    m.shownViewers = n
    right = 1824
    if n = invalid then
        m.barViewers.text = ""
        m.barEye.visible = false
        m.barTitle.width = right - m.barLeft
        return
    end if
    m.barViewers.text = formatViewers(n)
    nw = m.barViewers.boundingRect().width
    ' Centred on the bar's two lines, beside the badges, as on the phone.
    m.barViewers.translation = [right - nw, 47]
    m.barEye.translation = [right - nw - 46, besideY(m.barViewers, 36, "condensed", 44)]
    m.barEye.visible = true
    m.barTitle.width = right - nw - 46 - 24 - m.barLeft
end sub

' The title bar's second line, what you glance for first: quality, then which
' stream ("1080p30 · 6.2 Mbps · Admin · Stream 1").
function barLine(quality as String) as String
    parts = []
    if quality <> "" then parts.Push(quality)
    src = m.stream.source
    if src <> invalid and src <> "" then parts.Push(UCase(Left(src, 1)) + Mid(src, 2))
    if m.stream.streamNo <> invalid and m.stream.streamNo > 0 then parts.Push("Stream " + Int(m.stream.streamNo).ToStr())
    return parts.Join(" · ")
end function

' Working on it: our spinner in the middle, what's happening just under it
' (~25px below the spinner's bottom edge, however many lines).
sub showWorking(text as String)
    m.status.text = text
    ' Top-aligned just under the spinner, so a second line (falling back) grows
    ' downwards instead of up into it.
    m.status.vertAlign = "top"
    m.status.translation = [160, 600]
    m.status.visible = true
    showSpinner()
end sub

' No picture (starting, a new link, buffering): the game's poster, darkened,
' rather than black (user, 2026-10-28). None for a game without one.
sub showBackdrop()
    if not m.backdrop.visible then print logTime(); "[player] poster up ("; m.backdrop.loadStatus; ")"
    m.backdrop.visible = m.backdrop.uri <> ""
    ' Darkened already: the pause-before-dry's dim left over it made it
    ' darker, then lighter once a reconnect took the dim down (2026-11-15).
    if m.backdrop.visible then m.dryDim.visible = false
end sub

' (For a moment of black before the poster on a restart, 2026-11-01: whether
' it's loading the picture again.)
sub onBackdropLoad()
    print logTime(); "[player] poster "; m.backdrop.loadStatus
end sub

sub showSpinner()
    m.spinner.visible = true
    m.spinner.control = "start"
end sub

' Nothing more to wait for: the message alone, centred.
sub showFinal(text as String)
    m.spinner.visible = false
    m.spinner.control = "stop"
    hideFill()
    m.status.text = text
    m.status.vertAlign = "center"
    m.status.translation = [160, 440]
    m.status.visible = true
end sub

' A start's fill percent goes with it when it fails or starts over: left up, a
' stuck "0%" sat between the lines of what went wrong. The next start's
' buffering shows it again.
sub hideFill()
    m.startFill = false
    m.fillPct.visible = false
    m.pctTimer.control = "stop"
end sub

sub hideStatus()
    m.spinner.visible = false
    m.spinner.control = "stop"
    m.fillPct.visible = false
    m.status.visible = false
end sub

sub onError()
    if m.task.error = "offline" then
        ' No internet: wait, and look again in 10 seconds. Never counts as a try.
        m.task = invalid
        showWorking("Waiting for connection...")
        m.retry.duration = 10
        m.retry.control = "start"
        return
    end if
    ' The stream site itself down: every stream on it is too, so rather than
    ' fall back through them to the final screen, this one again every
    ' outageRetrySecs until the site answers, or Back. Not a try, like
    ' offline. Over the poster: it's been minutes, not a blip.
    if m.task.error = "sitedown" then
        print logTime(); "[player] the stream site is down: trying again every "; appPlayer().outageRetrySecs; " s"
        m.task = invalid
        m.siteDown = true
        m.restarts = 0
        m.stall.control = "stop"
        m.stuck.control = "stop"
        hideFill()
        if m.keptPicture then
            m.keptPicture = false
            m.dryDim.visible = false
            m.swapUrl = ""
            m.video.control = "stop"
            m.video.content = invalid
        end if
        showBackdrop()
        showWorking(siteDownText())
        m.retry.duration = appPlayer().outageRetrySecs
        m.retry.control = "start"
        return
    end if
    ' The source's server refused it: no reconnecting, that won't change.
    if Left(m.task.error, 9) = "refused: " then
        failedForGood(Mid(m.task.error, 10))
        return
    end if
    if m.restarts > 0 then
        ' A reconnect that didn't work: try again after a longer gap.
        reconnect(m.task.error)
        return
    end if
    failedForGood(m.task.error)
end sub

' The stream has failed for good (never started, or the reconnects gave up):
' move on to the next one like it, or say it's unavailable. HD for HD and SD for
' SD, then the other kind, best sources first, the same language if there is
' one, never one already tried. No limit: Back leaves any time. (As the phone
' app.)
sub failedForGood(reason as String)
    markFailed(m.stream.embedUrl)
    m.pendingReason = reason
    hideFill()
    ' Its stall watch goes with it: left running, it "reconnected" a stream
    ' that had already failed, over the message for the last one.
    m.stall.control = "stop"
    m.stuck.control = "stop"
    ' Only what the site lists for the game now (see refreshStreams): the list
    ' from when the player opened sent fallbacks after streams that were gone.
    ' Over the poster: the player is already let go, and the site can take a
    ' while to answer (12 s of black on 2026-11-08 while ppv was down).
    showBackdrop()
    showWorking(playerText("stoppedWorking", streamLabel(m.stream)))
    if gameOver() then m.checkEnded = true
    refreshStreams("fallback")
end sub

sub pickFallback(reason as String)
    ' The same kind first; when none of those are left, the other kind (an SD
    ' stream beats nothing when every HD one is down). Recently failed ones
    ' only after every other.
    tiers = [[], [], [], []]
    for each s in m.streams
        if not m.tried.DoesExist(s.embedUrl) then
            i = 0
            if s.hd <> m.stream.hd then i = 1
            if failedAt(s.embedUrl) > 0 then i = i + 2
            tiers[i].Push(s)
        end if
    end for
    left = []
    for each t in tiers
        if left.Count() = 0 then left = t
    end for
    if left.Count() = 0 then
        m.trying = ""
        m.fallbackFrom = ""
        n = Int(appPlayer().outageRetrySecs).ToStr()
        showFinal(reason + Chr(10) + playerText("retryingEvery").Replace("{n}", n) + Chr(10) + playerText("tvRetryKeys"))
        m.canRetry = true
        m.outageTimer.control = "start"
        return
    end if
    nxt = left[0]
    for each s in left
        if languageOf(s) = languageOf(m.stream) then
            nxt = s
            exit for
        end if
    end for
    from = playerText("stoppedWorking", streamLabel(m.stream))
    m.fallbackFrom = from
    m.trying = playerText("trying", streamLabel(nxt))
    switchTo(nxt, true)
end sub

' Every stream has failed and nothing's left: the round again by itself, as OK
' would, until one plays or Back. A whole site down, or its video host refusing
' every segment, gave up for good when it came back minutes later.
sub onOutageTimer()
    if not m.canRetry then return
    print logTime(); "[player] every stream failed: trying the round again"
    switchTo(retryStream(), false)
end sub

' The round again (by itself, or OK) starts from the stream picked, not the
' one that failed last: from that one, it was taken as picked, so the stream
' really picked was never looked for again. TNF's feeds came up together and
' it played the SD one, the HD one never offered (2026-12-03 19:37).
function retryStream() as Object
    if m.picked <> invalid then return m.picked
    return m.stream
end function

' The language itself, not the label around it: "English" and "English - NBC"
' are the same language.
function languageOf(s as Object) as String
    l = s.language
    if l = invalid then return ""
    l = LCase(l.Trim())
    for each sep in [" ", "-", "(", ",", "/"]
        at = Instr(1, l, sep)
        if at > 0 then l = Left(l, at - 1)
    end for
    return l
end function

' Play s in place of what's playing: the same screen, a fresh start. A pick from
' the streams row starts a new round of falling back; a fallback carries on.
sub switchTo(s as Object, fallback as Boolean)
    m.crawlHeld = false
    m.siteDown = false
    m.canRetry = false
    m.outageTimer.control = "stop"
    saveBest()
    m.best = invalid
    m.savedAt = invalid
    m.stall.control = "stop"
    m.stuck.control = "stop"
    m.retry.control = "stop"
    m.keptPicture = false
    m.dryDim.visible = false
    m.swapUrl = ""
    m.video.control = "stop"
    m.video.content = invalid
    if m.task <> invalid then
        m.task.unobserveField("status")
        m.task.unobserveField("error")
        m.task.unobserveField("streamUrl")
        m.task.unobserveField("quality")
        m.task.unobserveField("jumped")
        m.task.unobserveField("gap")
        m.task.unobserveField("lost")
        m.task.unobserveField("newLink")
        m.task.unobserveField("repeating")
        m.task.unobserveField("cdnCrawl")
        m.task.quit = true
        m.task = invalid
    end if
    if not fallback then
        m.tried = {}
        m.trying = ""
        m.fallbackFrom = ""
        m.picked = s
        m.sharedOutage = false
    end if
    stopBackWatch()
    m.tried[s.embedUrl] = true
    m.stream = s
    m.restarts = 0
    m.holdBack = 0
    m.ramp = 4
    m.banked = 0
    ' The bar waits for the new stream's quality, as at the start (until
    ' 1.0.113 only the first stream's).
    m.holdBar = true
    m.qualityKnown = false
    if m.holdTimer <> invalid then m.holdTimer.control = "stop"
    m.barTimer.control = "stop"
    endHold()
    closeRow()
    setShown(m.note, false, 250)
    start()
end sub

sub onRetry()
    start()
    if m.siteDown then showWorking(siteDownText()) else showWorking("Reconnecting...")
end sub

function siteDownText() as String
    n = Int(appPlayer().outageRetrySecs).ToStr()
    return playerText("siteUnreachable") + Chr(10) + playerText("retryingEvery").Replace("{n}", n)
end function

sub onStreamUrl()
    m.siteDown = false
    if m.keptPicture then
        m.keptPicture = false
        m.dryDim.visible = false
        m.swapTrim = false
        startOver(m.task.streamUrl)
        return
    end if
    m.served0 = m.task.servedSecs
    m.holeOwed = 0
    clearSkips()
    m.video.content = streamContent(m.task.streamUrl)
    ' Our spinner and the last status stay up until it plays (onVideoState).
    m.video.control = "play"
end sub

' Over a picture: the poster up, then the player stopped behind it and started
' on url. Stopped first, its picture went black at once while the poster came
' a moment later, a flash of black (the poster already loaded, 2026-11-01
' 14:25:53). The spinner with it: a pause before running dry, ended by a
' restart, took it down, and it came back only as the new player buffered,
' 0.7 s on (14:35:48).
sub startOver(url as String)
    showBackdrop()
    showSpinner()
    m.swapUrl = url
    m.swapTimer.control = "stop"
    m.swapTimer.control = "start"
end sub

sub onSwap()
    if m.swapUrl = "" or m.task = invalid then return
    url = m.swapUrl
    m.swapUrl = ""
    m.video.control = "stop"
    ' A new start of the player (restartAtLive), counted from here: the old one
    ' runs on behind the poster until now, and what it asked for meanwhile was
    ' counted as the new one's, then dropped unread (2026-12-03 20:19:07,
    ' 2026-12-06 13:16:43).
    if m.swapTrim then
        m.task.startedAgain = m.task.startedAgain + 1
        m.task.trim = true
    end if
    m.swapTrim = false
    m.startFill = true
    muteForFill()
    m.served0 = m.task.servedSecs
    m.holeOwed = 0
    clearSkips()
    m.video.content = streamContent(url)
    ' Our spinner and the last status stay up until it plays (onVideoState).
    m.video.control = "play"
end sub

function streamContent(url as String) as Object
    content = CreateObject("roSGNode", "ContentNode")
    content.url = url
    content.streamFormat = "hls"
    content.live = true
    ' Our bar shows the title (full width, and with the quality), so the
    ' player's own bar doesn't. Set here, before playback: changing the content
    ' once it's playing stalls the stream (see onQuality).
    content.title = ""
    return content
end function

' What's playing, in our title bar and remembered for the streams list. (Not in
' the player's own title: changing the Video's content, even just its title,
' mid-playback made the next segment take ~11s and the stream stall, every
' time. See DESIGN_NOTES.md.)
sub onQuality()
    q = m.task.quality
    label = qualityText(q)
    if label = "" then return
    m.barQuality.text = barLine(label)
    m.qualityKnown = true
    if m.holdBar and not m.backdrop.visible and m.video.state = "playing" then releaseBar()
    ' The list keeps the best resolution and frame rate this viewing reached (a
    ' dip just before leaving shouldn't stick), with the average bitrate while
    ' at that level: the stream's typical rate. Each viewing starts afresh, in
    ' case the feed behind a stream changes. (Same as the phone app.)
    fps = Int(q.fps + 0.5)
    better = m.best = invalid
    if not better then better = q.height > m.best.height or (q.height = m.best.height and fps > m.best.fps)
    if better then m.best = {height: q.height, fps: q.fps, sum: 0, n: 0}
    if q.height <> m.best.height or fps <> Int(m.best.fps + 0.5) then return
    m.best.sum = m.best.sum + q.mbps
    m.best.n = m.best.n + 1
    ' A reading per segment: save when the level changes, every half minute,
    ' and once more on leaving (onClosing).
    if better or m.savedAt = invalid or m.savedAt.TotalSeconds() > 30 then saveBest()
end sub

sub saveBest()
    if m.best = invalid or m.best.n = 0 then return
    label = qualityText({height: m.best.height, fps: m.best.fps, mbps: m.best.sum / m.best.n})
    if label = "" then return
    saveQuality(m.stream.embedUrl, label)
    m.savedAt = CreateObject("roTimespan")
end sub

sub onVideoState()
    st = m.video.state
    print logTime(); "[player] "; st; " "; m.video.errorMsg
    ' What it thought it had when it ran out anyway (the in-hand count reading
    ' high: the TV ran dry without pausing first, black or frozen).
    if st = "buffering" and m.recorded and not m.dryPaused and m.task <> invalid and m.video.position > 0 then print logTime(); "[player] in hand by the count: "; m.task.servedSecs - m.served0 - m.video.position; " s (handed "; m.task.servedSecs - m.served0; ", at "; m.video.position; ", "; m.task.readySecs; " s more here)"
    ' The old stream, paused under a reconnect (see reconnect): nothing it
    ' does counts.
    if m.keptPicture then return
    ' Not when a hold is about to pause it: no new frame drawn yet, the dimmed
    ' picture was black for the hold (2026-10-29 21:54, "poster for a bit then
    ' black"). The "playing" after the hold takes it down.
    ' Starting (a new stream, a reconnect or a restart), it plays with ~9 s in
    ' hand, and most pauses before running dry came 10-45 s into a start, six
    ' times in 40 minutes (2026-11-01). So it fills to the cushion first, under
    ' the poster and spinner the start already has ("the beginning is the
    ' best time to build up time since the user expects a spinner there
    ' anyway"): on as soon as it's in, ~3 s, not a set wait (12 s at every
    ' start, 1.0.135, was "painfully slow"). Not before a hold (it fills its
    ' own way), nor before the seek past what a restart had shown (filled
    ' after it, over the dimmed picture).
    fill = false
    ' (After a restart's seek past what it had shown, its "playing" is the one:
    ' skipped while still seeking, the start was never filled and its sound
    ' stayed off, 2026-11-08 13:53, "no audio?".)
    if st = "playing" and m.startFill and not m.holdPending and (not m.seeking or m.skipSeek) and m.task <> invalid then
        if not (m.skipAfterStart and m.task.skipSecs > 0.5) then
            m.skipSeek = false
            m.startFill = false
            fill = m.task.servedSecs - m.served0 - m.video.position + m.task.readySecs < appPlayer().tvStartFillSecs
            if not fill then unmuteFill()
        end if
    end if
    ' The poster stays through a restart's seek past what it had shown: down for
    ' the moment before it, it flashed back up for the seek (13:53).
    aboutToSkip = m.skipAfterStart and m.task <> invalid and m.task.skipSecs > 0.5
    if st = "playing" and not m.holdPending and not fill and not aboutToSkip then
        m.backdrop.visible = false
        ' The picture's up: the bar held for the start goes the usual few
        ' seconds from now, if the quality's known (else onQuality lets it go).
        if m.holdBar and m.qualityKnown then releaseBar()
    end if
    if st = "playing" then
        m.afterRestart = false
        ' (The position can catch up with our seek a moment later: not a skip.)
        if m.seeking then m.sought = CreateObject("roTimespan")
        m.seeking = false
        m.checkEnded = false
    end if
    if fill then
        fillFirst()
        return
    end if
    ' A replay is moved past first, then any hold: holding first left the
    ' rewound picture up for the hold (2026-10-22 00:02:45, "flashed back").
    if st = "playing" and m.spellPos <> invalid then
        checkReplay()
        if m.seeking then return
        if m.spellPos <> invalid then m.replayCheck.control = "start"
    end if
    ' After a hold: the picture and sound back only now, past any replay
    ' (uncovered as the hold ended, a rewound picture flashed up before the
    ' seek, 2026-10-26 23:00).
    if st = "playing" and m.uncover then uncover()
    if st = "playing" and m.holdPending then
        ' After a stall (rampUp) or a reconnect: wait a little longer behind
        ' the spinner, paused, while the source publishes on. Its segments stay
        ' listed (StreamTask keeps 45 s), so it resumes that much further
        ' behind live with that much more in hand.
        m.holdPending = false
        m.holding = true
        m.startFill = false
        ' It takes over from a pause before running dry that ran dry anyway:
        ' still marked paused, "playing" after the hold left the spinner up
        ' over the moving picture (2026-12-23 21:08:18, a minute or more).
        m.dryPaused = false
        m.fillAll = false
        m.fillFinishing = false
        m.fillPct.visible = false
        m.dryDim.visible = false
        ' (Its own mute, till it's uncovered.)
        m.fillMuted = false
        m.stall.control = "stop"
        ' Dimmed, the picture showing as when it pauses before running dry;
        ' black if a replay may be skipped once it's over (see uncover).
        if m.spellPos = invalid then m.holdCover.color = m.dimColor else m.holdCover.color = "0x000000FF"
        ' (Not the dim one over the poster, darkened already: after a restart
        ' "thumbnail got darker", 2026-12-28 22:17:22.)
        m.holdCover.visible = m.spellPos <> invalid or not m.backdrop.visible
        m.video.control = "pause"
        m.holdTimerBack.duration = m.holdBack
        m.holdTimerBack.control = "start"
        print logTime(); "[player] holding back "; m.holdBack; " s"
        return
    end if
    if st = "playing" and m.skipAfterStart and m.task <> invalid then
        ' Started again (restartAtLive) at the top of a list holding what it had
        ' played: on past that, within what it has in hand.
        m.skipAfterStart = false
        s = m.task.skipSecs
        if s > 0.5 then
            print logTime(); "[player] skipping "; Int(s); " s it has shown"
            ' (Half a second on: right at the edge, it fetched the last again.)
            ' Our seek: its buffering isn't running dry (it held 10 s for
            ' it, 2026-10-25).
            m.seeking = true
            m.skipSeek = true
            m.video.seek = m.video.position + s + 0.5
        end if
    end if
    if st = "playing" then
        if not m.dryPaused then hideStatus()
        m.stall.control = "stop"
        m.stuck.control = "stop"
        m.restarted = false
        m.restarts = 0
        if not m.recorded then
            m.recorded = true
            if m.match.id <> "" then recordRecent(m.match, m.stream)
            ' It works after all: no longer "Failed … ago".
            clearFailed(m.stream.embedUrl)
            ' The bar waits for the first quality reading; if none comes, let it
            ' go 10 s into playback anyway (as the phone app).
            if m.holdBar then
                m.holdTimer = m.top.createChild("Timer")
                m.holdTimer.duration = 10
                m.holdTimer.observeField("fire", "onHoldTimer")
                m.holdTimer.control = "start"
            end if
        end if
        ' Fell back to this one: say so briefly, then get out of the way.
        if m.trying <> "" then
            showNote(playerText("switchedTo", streamLabel(m.stream)))
            m.trying = ""
            m.fallbackFrom = ""
            if m.picked <> invalid and m.picked.embedUrl <> m.stream.embedUrl then startBackWatch()
        end if
    else if st = "buffering" then
        ' Mid-game, our spinner alone; while starting, the status is under it.
        ' The poster rather than black behind it.
        showSpinner()
        showBackdrop()
        m.stall.control = "stop"
        m.stall.control = "start"
        ' Mid-game only: while starting, segments in hand are normal. Once per
        ' spell of buffering (a restart buffers too).
        if m.task <> invalid then m.servedAtBuffering = m.task.servedSecs
        m.tookAt = invalid
        ' Ran dry, mid-game: hold a little once it's back (rampUp), and note
        ' where (see checkReplay). Once per spell; not for our own seek.
        m.replayCheck.control = "stop"
        if m.recorded and not m.afterRestart and not m.seeking and m.spellPos = invalid then
            rampUp()
            m.spellPos = m.video.position
        end if
        if m.recorded and not m.restarted then m.stuck.control = "start"
        ' Silence counts from the spinner on, not from a pause before it.
        m.quietSince.Mark()
        if m.recorded and not m.afterRestart and m.lostAt <> invalid then
            if m.lostAt.TotalSeconds() < 40 then m.lostTimer.control = "start"
        end if
    else if st = "paused" and m.dryPaused then
        ' Paused before running dry, it ran out anyway and buffered (the poster
        ' up), then played a moment and paused again, still told to: its
        ' "playing" had taken the spinner down, and the picture sat frozen
        ' with nothing on it for 47 s (2026-12-13 16:40:07). The pause's look
        ' back up.
        m.dryDim.visible = not m.backdrop.visible
        showSpinner()
    else if st = "paused" and (m.holding or m.status.visible) then
        ' (holding back, or paused for something else)
    else if st = "paused" then
        hideStatus()
    else if st = "error" then
        reconnect("Playback failed: " + m.video.errorMsg)
    end if
end sub

' Ran dry, mid-game, and playing again from further back: the player rewinds
' when it starts again, inside what it has (no segment asked for, 2026-10-19
' 20:51) or asking again for segments it played (seven times in 25 s,
' 2026-10-19 23:03), and replays 10-20 s. On from where it ran dry instead:
' a spinner while the video comes, not a replay. Checked as it plays and a
' second on (its position can lag), once per spell; not after restartAtLive,
' which starts at the top of its list on purpose.
sub checkReplay()
    if m.spellPos = invalid then return
    back = m.spellPos - m.video.position
    if back > 3 then
        print logTime(); "[player] playing again "; Int(back); " s back from where it ran dry: on to there"
        m.seeking = true
        m.video.seek = m.spellPos
        m.spellPos = invalid
    end if
end sub

sub onReplayCheck()
    ' Paused for a hold: checked once it plays after it (giving up here let a
    ' 14 s rewind replay after the hold, 2026-10-25).
    if m.holding or m.holdPending then return
    if m.video.state = "playing" then checkReplay()
    m.spellPos = invalid
end sub

' The next hold: 4 s, then 6 at most each, and never past 30 s banked in all
' (going past it, a reconnect held 40 s, 2026-10-23). Up to 12 s each, a 0.3 s
' stall became a 12 s spinner (2026-10-25): the user would rather have short
' ones.
function nextStep() as Integer
    n = m.ramp
    if n > 6 then n = 6
    if m.banked + n > 30 then n = 30 - m.banked
    if n < 0 then n = 0
    m.ramp = m.ramp + 2
    return n
end function

' Each stall mid-game, once the picture is back, holds it a little: 4 s,
' then 6 s each, up to 30 s in all (StreamTask lists 45 s, and the player
' keeps ~12 of it). At the edge, with nothing banked, a source that stood still
' 13-20 s or a slow segment meant a spinner (ten times 2026-10-08 to -19);
' holding 12 s at every start (1.0.135) cost every start that long, steady
' stream or not ("painfully slow"). This way a steady stream never waits, and
' a flaky one banks only what it needs to stop stalling.
sub rampUp()
    if m.banked >= 30 then return
    m.holdBack = nextStep()
    pendHold()
    m.banked = m.banked + m.holdBack
    print logTime(); "[player] ran dry: holding "; m.holdBack; " s once it's back ("; m.banked; " s banked)"
end sub

' A hold to come, muted till it's over: playing for the moment before the
' hold paused it let a blip of sound through (2026-10-26 22:28).
sub pendHold()
    m.holdPending = true
    m.video.mute = true
end sub

' The hold's done: play on, still covered until it's playing (see
' onVideoState). Unless it never paused: then uncovered now.
sub onHoldBack()
    if not m.holding then return
    m.holding = false
    m.video.control = "resume"
    if m.video.state = "paused" then m.uncover = true else uncover()
end sub

sub uncover()
    m.uncover = false
    m.holdCover.visible = false
    m.video.mute = false
end sub

' No hold back in progress or waiting (a new stream, a reconnect, leaving).
sub endHold()
    m.holdPending = false
    m.holding = false
    m.holdTimerBack.control = "stop"
    uncover()
    if m.dryPaused then endDryPause()
end sub

' Each half second: the video the player has in hand past the picture (what
' StreamTask handed it since it started, less its position; 10-20 s on a
' steady stream, 2026-10-28). Near none and nothing new coming: pause it
' ourselves, a spinner over the dimmed picture, before it runs dry, which
' blanks the picture (the Roku's buffering, "definitely jarring", 2026-10-23)
' and often replays. On again with a cushion in hand (tvCushionSecs, or the
' next hold's step if more; see rampUp): the hold, with the picture up. ppv's
' source stalls up to ~9 s and catches up again; refilled to 6-8 s, the next
' stall drained it and it paused again, about every couple of minutes
' (2026-11-01). Paused here it's near live (nothing more to hand over), so the
' cushion is how far behind it plays, not adding up like the holds. If the
' player's buffer is full short of it (a higher-bitrate stream), on once
' nothing more has come for 5 s while StreamTask holds segments it hasn't
' asked for (readySecs); with none there it's the source that's stalled, and
' going on then at 7 s froze it again (14:00:27). If it runs dry anyway,
' buffering's path (rampUp, the hold) is as before.
sub onDryCheck()
    if m.task = invalid or m.video.content = invalid then return
    checkQuiet()
    checkJam()
    ahead = m.task.servedSecs - m.served0 - m.video.position
    ' Less than nothing in hand can't be: the position jumped over a gap
    ' nothing measured. Left that far low, the count never reached the cushion
    ' that ends a pause (-4 s with video playing, 2026-12-23 21:08:07). It's
    ' playing, so it has some: the cushion, as steady it holds 10-20 s. (From
    ' 0, it paused twice more with 16 s here the full player didn't ask for,
    ' then started a new one: staged.)
    if ahead < -0.5 and m.video.state = "playing" and not m.seeking and not m.holding then
        print logTime(); "[player] the count says "; ahead; " s in hand (position "; m.video.position; "): counting again from the cushion"
        ahead = appPlayer().tvCushionSecs
        m.served0 = m.task.servedSecs - m.video.position - ahead
    end if
    ' Starting, 0% while the player buffers, before the fill (see showFillPct).
    if m.startFill and m.video.state = "buffering" then
        if not m.fillPct.visible then
            m.pctShown = 0
            m.pctTarget = 0
            m.pctBase = invalid
            m.fillPct.text = playerText("tvFillPercent").Replace("{n}", "0")
            m.fillPct.visible = true
        end if
        return
    end if
    if m.dryPaused then
        if m.fillFinishing then return
        ' Filling at the start, what StreamTask holds for it counts too (see
        ' fillFirst).
        have = ahead
        if m.fillAll then have = ahead + m.task.readySecs
        ' Still coming: not stalled, however long the cushion takes.
        if m.fillAll then showFillPct(have, m.dryResumeAt)
        if have > m.dryLast + 0.1 then
            if not m.fillAll then print logTime(); "[player] more in hand while paused ("; have - m.dryLast; " s): the stall's 20 s start again"
            m.dryLast = have
            m.dryStill.Mark()
            m.stall.control = "stop"
            m.stall.control = "start"
        end if
        ' Paused before running dry, a segment StreamTask got that the player
        ' hasn't asked for yet is still coming too: the stall reconnected 1.4 s
        ' after one came, as ppv's stall ended (2026-11-08 14:28:41).
        ' Counted from what StreamTask got, not the position: paused, only
        ' that means more came. Only past the most it has had: segments
        ' downloaded past one the source won't give drop out of readySecs as
        ' the list moves on and newer ones come, so the sum dips and comes
        ' back with nothing the player can use, and starting the 20 s again
        ' at each comeback kept it spinning until the Roku gave up on its own
        ' and blanked to the poster (45 s, 2026-11-13).
        got = m.task.servedSecs + m.task.readySecs
        if m.dryGot = invalid then m.dryGot = got
        if got > m.dryGot + 0.1 then
            print logTime(); "[player] more came while paused ("; got - m.dryGot; " s): the stall's 20 s start again"
            m.dryGot = got
            m.stall.control = "stop"
            m.stall.control = "start"
        end if
        if m.fillAll then
            ' Nothing more for 6 s: on with what it has rather than wait for
            ' the stall's reconnect.
            full = have >= m.dryFloor and m.dryStill.TotalMilliseconds() >= 6000
        else
            ' Or, with too little in the player for that, the whole cushion
            ' here untaken: paused, the player sometimes asks for nothing, so
            ' playing is what gets it to (2026-11-15 00:36: 0.5 s in it, 41 s
            ' here after 39 s, none asked for, until 42 s in its paused spot
            ' fell out of the 45 s list, it went to buffering and the poster,
            ' and asked for the newest). After 1.5 s, not 5, with 6 s or more
            ' here: then it's the player, not the source (the user, of 5 s
            ' pauses and nudges before a restart: "really clunky",
            ' 2026-11-29 15:46).
            waitMs = 5000
            if m.task.readySecs >= 6 then waitMs = 1500
            full = m.dryStill.TotalMilliseconds() >= waitMs and m.task.readySecs > 0 and (ahead >= m.dryFloor or ahead + m.task.readySecs >= m.dryResumeAt)
        end if
        if m.fillAll and (have >= m.dryResumeAt or full) then
            print logTime(); "[player] "; Int(ahead); " s in hand and "; Int(m.task.readySecs); " s more here: on"
            ' The count runs to 100 first, then it plays (see onPctTick).
            m.fillFinishing = true
            m.pctTarget = 100
            m.pctTimer.control = "start"
        else if not m.fillAll and (ahead >= m.dryResumeAt or full) then
            if full and ahead < m.dryFloor then
                print logTime(); "[player] "; ahead; " s in hand, "; Int(m.task.readySecs); " s more here it isn't asking for: on again so it does"
                m.nudgeServed = m.task.servedSecs
            else if full and ahead < m.dryResumeAt then
                print logTime(); "[player] "; Int(ahead); " s in hand, buffer full ("; Int(m.task.readySecs); " s more here untaken): on again"
            else
                print logTime(); "[player] "; Int(ahead); " s in hand: on again"
            end if
            resumeFromDry()
        end if
        return
    end if
    if m.video.state <> "playing" or not m.recorded or m.holding or m.holdPending or m.seeking then return
    at = appPlayer().tvDryPauseMs / 1000
    if ahead >= at then return
    ' Played on to make it ask and, twice in a row, it asked for nothing
    ' before running low again: past a hole a missed segment left, it had
    ' stopped asking at all, and pausing again looped every 5 s, each pause's
    ' "more came" starting the stall's 20 s again, for a minute until it went
    ' to buffering (2026-11-29 14:31:42). Twice, as one nudge it answers only
    ' after its half second of play is no loss.
    if m.nudgeServed <> invalid then
        if m.task.servedSecs > m.nudgeServed + 0.1 then
            m.nudgeMisses = 0
        else
            m.nudgeMisses = m.nudgeMisses + 1
        end if
        m.nudgeServed = invalid
        m.jamSince = invalid
        if m.nudgeMisses >= 2 then
            m.nudgeMisses = 0
            ' The source fine (segments here it isn't taking): a new player
            ' on the same link at live, not a new browser session (4.5 s of
            ' it, 15:46:29). Again within a minute, that didn't cure it: the
            ' full reconnect.
            if m.task.readySecs > 0 and (m.nudgeRestart = invalid or m.nudgeRestart.TotalMilliseconds() > 60000) then
                print logTime(); "[player] played on twice to make it ask and it asked for nothing: a new player at live"
                if m.nudgeRestart = invalid then m.nudgeRestart = CreateObject("roTimespan")
                m.nudgeRestart.Mark()
                restartAtLive(false)
            else
                print logTime(); "[player] played on twice to make it ask and it asked for nothing"
                reconnect("The player stopped asking for the stream")
            end if
            return
        end if
    end if
    m.dryPaused = true
    m.video.control = "pause"
    m.dryDim.visible = true
    showSpinner()
    ' As when it buffers: if nothing comes, the stall reconnects.
    m.stall.control = "stop"
    m.stall.control = "start"
    n = 0
    if m.banked < 30 then n = nextStep()
    m.banked = m.banked + n
    m.dryFloor = at + n
    m.dryResumeAt = appPlayer().tvCushionSecs
    if m.dryResumeAt < m.dryFloor then m.dryResumeAt = m.dryFloor
    m.dryLast = ahead
    m.dryGot = invalid
    m.dryStill.Mark()
    m.quietSince.Mark()
    print logTime(); "[player] "; ahead; " s in hand: paused before running dry, on at "; m.dryResumeAt; " s ("; m.banked; " s banked)"
    if crawlDue() then crawlFallBack()
end sub

sub endDryPause()
    m.dryPaused = false
    m.fillAll = false
    m.fillPct.visible = false
    m.dryDim.visible = false
    m.stall.control = "stop"
    unmuteFill()
    hideStatus()
end sub

' On from a pause, the spinner down as it's told to play. (Kept up until the
' position moved, it stayed over the moving picture: the position steps every
' 0.5 s, and the user saw "a delay on both sides", 2026-12-13.)
' Told to play on while it's buffering, though, nothing is moving: the spinner
' stays and the stall's 20 s start again. endDryPause had taken both away, and
' with no new state to bring them back the poster sat there alone, nothing left
' to reconnect, until the app was opened again (2026-12-28 22:07:03).
sub resumeFromDry()
    dry = m.video.state = "buffering"
    endDryPause()
    m.video.control = "resume"
    m.jamServed = m.task.servedSecs
    m.jamSince = CreateObject("roTimespan")
    if not dry then return
    showSpinner()
    m.stall.control = "stop"
    m.stall.control = "start"
end sub

' Told to play on, it's buffering 3 s later with segments here for it and has
' taken none: jammed (on a repeat of the segment before it, 2026-12-28
' 22:06:56). Started again at live on the same link, not left to the stall's
' 20 s and a reconnect (33 s off the picture, staged). Only after being told
' to play on: segments here untaken don't say it alone (see onStuck). Once per
' spell, as onStuck; then the stall, as before.
sub checkJam()
    if m.jamSince = invalid then return
    ms = m.jamSince.TotalMilliseconds()
    if m.task.servedSecs > m.jamServed + 0.1 or (m.video.state <> "buffering" and ms > 10000) then
        m.jamSince = invalid
        return
    end if
    if m.video.state <> "buffering" or ms < 3000 or m.task.readySecs < 6 then return
    m.jamSince = invalid
    if m.restarted then return
    m.restarted = true
    m.stuck.control = "stop"
    print logTime(); "[player] told to play on and it takes nothing, "; Int(m.task.readySecs); " s here: starting it again at live"
    restartAtLive(false)
end sub

' Paused at its first "playing" until it has the cushion in hand (see
' onVideoState): onDryCheck's pause, under the poster (no frame drawn yet) or,
' after a restart's seek, the dimmed picture; muted, so no blip of sound gets
' through first. Past what the player holds (~13 s at 12.8 Mbps, its buffer
' full by size), the segments StreamTask has downloaded for it and it hasn't
' taken count too (readySecs): a stall uses those up before the player's own.
' To tvStartFillSecs in all (the user: "i don't care how long the initial
' spinner is ... i'd much rather have no spinners once live"), or on with 12 s
' or more if nothing more comes for 6 s.
sub fillFirst()
    ahead = m.task.servedSecs - m.served0 - m.video.position
    c = appPlayer().tvStartFillSecs
    m.fillAll = true
    m.fillFinishing = false
    m.pctBase = invalid
    m.dryPaused = true
    m.video.control = "pause"
    muteForFill()
    m.dryDim.visible = not m.backdrop.visible
    showSpinner()
    m.stall.control = "stop"
    m.stall.control = "start"
    m.dryFloor = appPlayer().tvCushionSecs
    m.dryResumeAt = c
    m.dryLast = ahead + m.task.readySecs
    m.dryGot = invalid
    m.dryStill.Mark()
    showFillPct(m.dryLast, c)
    print logTime(); "[player] "; Int(ahead); " s in hand at the start: filling to "; c; " s first"
end sub

' How much of the start's fill is in, inside the spinner (the user: "some idea
' when it'll load"). Only this part of a start can say: finding the stream and
' its link can't tell how long they'll take.
' How much of the wait is done, not of the video: what it has when the fill
' starts (base) counts as 0. StreamTask downloads the source's three newest
' segments at once, ~9 s arriving within a second, so a count of the video
' always opened at ~40% (2026-11-01 15:24); what comes after arrives about as
' fast as it plays, so this moves evenly with the clock, a fair "how long".
' It glides to each new figure rather than jumping: video comes in 3 s pieces
' ("it showed like 3 different numbers"). And it runs to 100 before the
' picture starts, also when it goes on short of the fill: it stopped at 95
' (2026-11-01 15:04:26).
sub showFillPct(have as Float, target as Float)
    if m.pctBase = invalid then m.pctBase = have
    n = 99
    if target > m.pctBase then n = 100 * (have - m.pctBase) / (target - m.pctBase)
    if n > 99 then n = 99
    if n < 0 then n = 0
    if not m.fillPct.visible then
        m.pctShown = n
        m.fillPct.text = playerText("tvFillPercent").Replace("{n}", Int(n).ToStr())
        m.fillPct.visible = true
    end if
    m.pctTarget = n
    m.pctTimer.control = "start"
end sub

sub onPctTick()
    if not (m.dryPaused and m.fillAll) and not (m.startFill and m.fillPct.visible) then
        m.pctTimer.control = "stop"
        m.fillFinishing = false
        return
    end if
    if m.fillFinishing and m.pctShown >= 100 then
        ' 100 has been up a tick: on.
        m.pctTimer.control = "stop"
        m.fillFinishing = false
        m.fillAll = false
        resumeFromDry()
        return
    end if
    gap = m.pctTarget - m.pctShown
    if gap <= 0 then return
    stepBy = gap * 0.2
    if stepBy < 0.5 then stepBy = 0.5
    if m.fillFinishing and stepBy < 10 then stepBy = 10
    m.pctShown = m.pctShown + stepBy
    if m.pctShown > m.pctTarget then m.pctShown = m.pctTarget
    m.fillPct.text = playerText("tvFillPercent").Replace("{n}", Int(m.pctShown).ToStr())
end sub

' Silent from before a start first plays: it sounded for the moment before
' the fill paused it (15:04:16, "a blip of audio").
sub muteForFill()
    m.video.mute = true
    m.fillMuted = true
end sub

sub unmuteFill()
    if not m.fillMuted then return
    m.fillMuted = false
    m.video.mute = false
end sub

' The bar held for a start goes after the usual few seconds.
sub releaseBar()
    m.holdBar = false
    m.barTimer.control = "stop"
    m.barTimer.control = "start"
end sub

sub onHoldTimer()
    ' Only for a stream that never gives a quality reading: with one, the bar
    ' waits for the picture instead (10 s after the first play was mid-fill).
    if not m.holdBar or m.qualityKnown then return
    m.holdBar = false
    showBar()
end sub

' The bar goes after a few seconds, and the pill and row with it.
sub onBarTimer()
    if m.holdBar then return
    setShown(m.bar, false)
    setShown(m.pill, false)
    ' Going by itself, the row fades with the bar (closed by hand, at once).
    m.rowOpen = false
    setShown(m.row, false)
end sub

sub showBar()
    ' The stream picked is back: offered with the bar, where the pill goes.
    if m.backReady and not m.rowOpen and not m.note.shown then showBackNote(5000)
    setShown(m.bar, true)
    placeSkip()
    setShown(m.pill, not m.rowOpen and not m.note.shown and hasRow())
    m.barTimer.control = "stop"
    ' Longer with the row open, to read the cards.
    if m.rowOpen then m.barTimer.duration = 8 else m.barTimer.duration = 5
    m.barTimer.control = "start"
end sub

' ---- the streams row ----------------------------------------------------------

' This game's other streams: the same HD/SD as what's playing first, then the
' rest, best sources first within each; recently failed ones last, so they only
' show when there's room.
function rowStreams() as Object
    tiers = [[], [], [], []]
    for each s in m.streams
        if s.embedUrl <> m.stream.embedUrl then
            i = 0
            if s.hd <> m.stream.hd then i = 1
            if failedAt(s.embedUrl) > 0 then i = i + 2
            tiers[i].Push(s)
        end if
    end for
    ordered = []
    for each t in tiers
        ordered.Append(t)
    end for
    out = []
    for each s in ordered
        if out.Count() >= appPlayer().rowThisGame then exit for
        out.Push(s)
    end for
    return out
end function

' Other games played recently, still on the site's list and started.
function rowRecent() as Object
    out = []
    now = nowSeconds()
    for each r in recentGames()
        if out.Count() >= appPlayer().rowRecent then exit for
        ok = r.match <> invalid and r.match.id <> m.match.id and matchSeconds(r.match) <= now
        if ok and m.currentIds <> invalid then
            ok = m.currentIds.DoesExist(r.match.id)
            if not ok and r.match.title <> invalid then ok = m.currentIds.DoesExist("t:" + gameKey(r.match.title))
        end if
        if ok then out.Push(r)
    end for
    return out
end function

function hasRow() as Boolean
    return rowStreams().Count() > 0 or rowRecent().Count() > 0
end function

sub openRow()
    if m.rowOpen or not hasRow() then return
    m.rowOpen = true
    m.rowFocus = -1
    renderRow()
    setShown(m.row, true, 0)
    ' At once, as the phone's: fading, it lay over the row for a moment.
    setShown(m.pill, false, 0)
    showBar()
    ' This game's streams as they are now (pulled ones aren't offered), and
    ' which RECENT games are still on.
    checkCurrent()
    refreshStreams("row")
end sub

' Finished games drop out of RECENT: keep those on the site's live list, and
' 24/7 channels (no start time) still on its full list, which they aren't on
' the live one. The full list alone won't do: it keeps games for hours after
' they end. Checked when the player opens, so the row rarely changes once it's
' up, and again at most once a minute.
sub checkCurrent()
    if m.currentAt <> invalid and m.currentAt.TotalSeconds() <= 60 then return
    m.currentAt = CreateObject("roTimespan")
    m.allApi = CreateObject("roSGNode", "ApiTask")
    m.allApi.requests = {live: backendUrl("live"), all: backendUrl("all")}
    m.allApi.observeField("results", "onAllLoaded")
    m.allApi.control = "run"
end sub

sub onAllLoaded()
    live = ParseJson(m.allApi.results.live)
    list = ParseJson(m.allApi.results.all)
    if type(live) <> "roArray" or type(list) <> "roArray" then return
    ids = {}
    for each mt in live
        if mt.id <> invalid then ids[mt.id] = true
        ' The same game can be listed twice, under different ids: MNF was
        ' watched as "Philadelphia Eagles vs Dallas Cowboys" while the live list
        ' had "Dallas Cowboys vs Philadelphia Eagles", so RECENT dropped it as
        ' finished (2026-10-26).
        if type(mt.title) = "roString" or type(mt.title) = "String" then ids["t:" + gameKey(mt.title)] = true
    end for
    for each mt in list
        if mt.id <> invalid and matchSeconds(mt) <= 0 then ids[mt.id] = true
    end for
    m.currentIds = ids
    if m.rowOpen then renderRow()
    syncPill()
end sub

' The pill only while there's a row behind it: the row can empty after the pill
' shows (the recent game that put it there turns out finished once the site's
' list arrives), and a pill that opened nothing looked broken (2026-10-28).
sub syncPill()
    if m.bar.shown and not m.rowOpen and not m.note.shown then setShown(m.pill, hasRow(), 0)
end sub

sub closeRow()
    m.rowOpen = false
    setShown(m.row, false, 0)
    ' The pill back in its place at once (only the bar's own coming and going
    ' fades it), as on the phone.
    if m.bar.shown and not m.note.shown and hasRow() then setShown(m.pill, true, 0)
end sub

' Cards along the bottom: THIS GAME, a divider, RECENT. All the same size, the
' same three slots in each (top row, name, details). Focus starts on the first
' recent game, else the first of this game's streams.
sub renderRow()
    t = theme()
    ' The card that has focus, to keep it there if the row changes under it
    ' (finished games dropping out when the site's list arrives).
    focusedKey = ""
    if m.rowFocus >= 0 and m.rowFocus < m.rowCards.Count() then focusedKey = cardKey(m.rowCards[m.rowFocus])
    m.row.removeChildrenIndex(m.row.getChildCount(), 0)
    bg = m.row.createChild("Rectangle")
    bg.translation = [0, 770]
    bg.width = 1920
    bg.height = 310
    bg.color = overlayColor()
    m.rowCards = []
    cw = 272
    ch = 190
    top = 836
    x = 80
    streams = rowStreams()
    recent = rowRecent()
    m.rowSplit = streams.Count()
    if streams.Count() > 0 then
        mkLabel(m.row, playerText("thisGame"), bodyFont(22), t.textDim, x, 790, 600, 34)
        for each s in streams
            m.rowCards.Push({kind: "stream", stream: s, x: x})
            x = x + cw + 16
        end for
    end if
    m.divider = invalid
    if streams.Count() > 0 and recent.Count() > 0 then
        x = x + 10
        m.divider = m.row.createChild("Rectangle")
        m.divider.translation = [x, top]
        m.divider.width = 3
        m.divider.height = ch
        x = x + 33
    end if
    if recent.Count() > 0 then
        mkLabel(m.row, playerText("recent"), bodyFont(22), t.textDim, x, 790, 600, 34)
        for each r in recent
            m.rowCards.Push({kind: "recent", recent: r, x: x})
            x = x + cw + 16
        end for
    end if
    ' Opening: the first recent game, else the first of this game's streams.
    ' (Starting on the divider, one step from either side, read as a stop you
    ' could never get back to.)
    m.rowFocus = -1
    for i = 0 to m.rowCards.Count() - 1
        if focusedKey <> "" and cardKey(m.rowCards[i]) = focusedKey then m.rowFocus = i
    end for
    if m.rowFocus = -1 then
        if m.rowSplit < m.rowCards.Count() then m.rowFocus = m.rowSplit else m.rowFocus = 0
    end if
    for i = 0 to m.rowCards.Count() - 1
        drawCard(m.rowCards[i], top, cw, ch, i = m.rowFocus)
    end for
    if m.divider <> invalid then m.divider.color = t.divider
end sub

' A label that wraps to up to `lines` lines from the top of its box. The
' Roku's own gap between wrapped lines is wide for these fonts: it left a hole
' between a description's two lines, and pushed a matchup's second line out of
' its box, so the label cut it to one line instead of wrapping. So the lines
' sit close, as on the phone.
function mkWrapped(parent as Object, text as String, font as Object, color as String, x as Float, y as Float, w as Float, h as Float, lines as Integer) as Object
    l = parent.createChild("Label")
    l.wrap = true
    l.maxLines = lines
    l.lineSpacing = 0
    l.width = w
    l.height = h
    l.vertAlign = "top"
    l.horizAlign = "left"
    l.font = font
    l.color = color
    l.translation = [x, y]
    l.text = text
    return l
end function

function cardKey(c as Object) as String
    if c.kind = "stream" then return c.stream.embedUrl
    return "recent:" + c.recent.match.id
end function

sub drawCard(c as Object, top as Integer, w as Integer, h as Integer, focused as Boolean)
    t = theme()
    g = m.row.createChild("Group")
    g.translation = [c.x, top]
    if focused then
        mkCard(g, 0, 0, w, h, t.cardHighest)
        mkCard(g, 0, 0, w, h, t.primary, "ring")
    else
        mkCard(g, 0, 0, w, h, t.card)
    end if
    pad = 18
    if c.kind = "stream" then
        s = c.stream
        tagColor = t.sd
        tag = "SD"
        if s.hd = true then
            tagColor = t.hd
            tag = "HD"
        end if
        mkCard(g, pad, pad, 64, 40, tagColor, "chip")
        mkLabel(g, tag, condensed("Bold", 26), t.bg, pad, pad - capsShift("condensed", 26), 64, 40, "center")
        mkLabel(g, streamName(s), condensed("SemiBold", 36), t.text, pad, 70, w - 2 * pad, 46)
        note = failedNote(s.embedUrl)
        if note <> "" then
            ' A recent failure takes the quality's place, in its own colour; a
            ' label has one colour, so the language goes on the line below.
            mkLabel(g, note, bodyFont(22), t.failed, pad, 116, w - 2 * pad, 31)
            if s.language <> invalid and s.language <> "" then mkLabel(g, s.language, bodyFont(22), t.textDim, pad, 147, w - 2 * pad, 31)
        else
            q = qualityLabel(s.embedUrl)
            if q = "" then q = playerText("notPlayed")
            if s.language <> invalid and s.language <> "" then q = q + " · " + s.language
            ' The name is one line here, so the details can have two. (Two lines of
            ' Roboto 22 need ~62px: at 60 only one fit, and it was cut off.)
            mkWrapped(g, q, bodyFont(22), t.textDim, pad, 116, w - 2 * pad, 70, 2)
        end if
    else
        r = c.recent
        teams = orderedTeams(r.match)
        icon = sportIcon(r.match.category)
        if teams <> invalid then
            for i = 0 to 1
                b = g.createChild("TeamBadge")
                b.translation = [pad + i * 30, pad - 2]
                b.fallback = icon
                if teams[i].badge <> invalid then b.badge = teams[i].badge
                b.size = 44
            end for
        else
            b = g.createChild("TeamBadge")
            b.translation = [pad, pad - 2]
            b.fallback = icon
            b.cover = posterUrl(r.match)
            b.size = 44
        end if
        ' Sized like the phone's cards for their width, so a matchup breaks
        ' between the teams and both lines fit.
        mkWrapped(g, r.match.title, condensed("SemiBold", 29), t.text, pad, 64, w - 2 * pad, 84, 2)
        ' Quality first (what you glance for), then which stream.
        q = qualityLabel(r.stream.embedUrl)
        detail = streamName(r.stream)
        if q <> "" then detail = q.Split(" · ")[0] + " · " + detail
        mkLabel(g, detail, bodyFont(22), t.textDim, pad, h - 44, w - 2 * pad, 34)
    end if
end sub

' A recent game's stream: that game becomes the one playing, and its streams
' load (as the site lists them now) for the row and for falling back.
sub playRecent(r as Object)
    m.match = r.match
    m.streams = [r.stream]
    switchTo(r.stream, false)
    refreshStreams("recent")
end sub

' This game's streams as the site lists them now: its sources change (a game
' winding down loses them one by one), and the ones remembered with a recent
' game may be long gone (the old links still answer, then fail). Two steps:
' the game's current entry, then its sources' streams. The sources from both
' of the site's lists: they can disagree (2026-10-10, Oklahoma-Texas: admin on
' the live list, only golf on the full one, so the row lost all four admin
' streams), and 24/7 channels are only on the full one.
' Then `after`: "fallback" picks the next stream, "recent" moves on at once if
' the stream being tried isn't listed any more, "row" redraws the row. If the
' site can't be reached or no longer lists the game, the streams stay as they
' were. One at a time; a later request's `after` wins if it matters more.
sub refreshStreams(after as String)
    rank = {check: 0, row: 1, recent: 2, fallback: 3}
    if m.refreshing = true then
        if m.refreshAfter = "" or rank[after] > rank[m.refreshAfter] then m.refreshAfter = after
        return
    end if
    m.refreshing = true
    m.refreshAfter = after
    m.refreshFor = m.match.id
    m.refreshApi = CreateObject("roSGNode", "ApiTask")
    m.refreshApi.requests = {all: backendUrl("all"), live: backendUrl("live")}
    m.refreshApi.observeField("results", "onRefreshAll")
    m.refreshApi.control = "run"
end sub

sub onRefreshAll()
    found = invalid
    seen = {}
    listed = 0
    for each key in ["live", "all"]
        list = ParseJson(m.refreshApi.results[key])
        if type(list) = "roArray" then
            listed = listed + 1
            for each mt in list
                if mt.id <> invalid and mt.id = m.refreshFor and type(mt.sources) = "roArray" then
                    if found = invalid then
                        found = mt
                        for each s in mt.sources
                            seen[s.source + "/" + s.id] = true
                        end for
                    else
                        for each s in mt.sources
                            if not seen.DoesExist(s.source + "/" + s.id) then
                                seen[s.source + "/" + s.id] = true
                                found.sources.Push(s)
                            end if
                        end for
                    end if
                end if
            end for
        end if
    end for
    ' Gone only if both lists came back and neither has it (not an API error).
    m.matchGone = found = invalid and listed = 2 and m.refreshFor = m.match.id
    if found = invalid or m.refreshFor <> m.match.id then
        afterRefresh()
        return
    end if
    m.refreshMatch = found
    requests = {}
    for i = 0 to found.sources.Count() - 1
        s = found.sources[i]
        requests["s" + i.ToStr()] = backendUrl("stream", s.source, s.id)
    end for
    if requests.Count() = 0 then
        m.streams = []
        afterRefresh()
        return
    end if
    m.streamsApi = CreateObject("roSGNode", "ApiTask")
    m.streamsApi.requests = requests
    m.streamsApi.observeField("results", "onRefreshStreams")
    m.streamsApi.control = "run"
end sub

sub onRefreshStreams()
    mt = m.refreshMatch
    if mt.id = m.match.id then
        groups = []
        for i = 0 to mt.sources.Count() - 1
            list = ParseJson(m.streamsApi.results["s" + i.ToStr()])
            if type(list) = "roArray" and list.Count() > 0 then groups.Push({rank: sourceRank(mt.sources[i].source), index: i, streams: list})
        end for
        groups.SortBy("index")
        groups.SortBy("rank")
        all = []
        for each g in groups
            all.Append(g.streams)
        end for
        m.streams = all
    end if
    afterRefresh()
end sub

sub afterRefresh()
    after = m.refreshAfter
    m.refreshing = false
    m.refreshAfter = ""
    syncPill()
    if m.checkEnded and m.matchGone and gameOver() then
        showEnded()
        return
    end if
    if after = "fallback" then
        pickFallback(m.pendingReason)
    else if after = "recent" then
        listed = false
        for each s in m.streams
            if s.embedUrl = m.stream.embedUrl then listed = true
        end for
        if m.streams.Count() > 0 and not listed then failedForGood("This stream isn't listed any more")
    else if after = "row" then
        if m.rowOpen then renderRow()
    end if
end sub

' After falling back: which stream took over, briefly, where the pill sits.
sub showNote(text as String, ms = 0 as Integer)
    m.backNote = false
    t = theme()
    m.note.removeChildrenIndex(m.note.getChildCount(), 0)
    ' Measure the text, then draw the background first and the text over it.
    l = mkLabel(m.note, text, bodyFont(28), t.text, 0, 0, 0, 56)
    lw = l.boundingRect().width
    m.note.removeChild(l)
    w = lw + 36 + 12 + 48
    x = (1920 - w) / 2
    mkCard(m.note, x, 1000, w, 56, overlayColor(), "chip")
    mkPoster(m.note, "pkg:/images/icons/" + appPlayerIcons().switched + ".png", x + 24, 1000 + 10, 36, 36, t.text)
    l.translation = [x + 24 + 36 + 12, 1000]
    m.note.appendChild(l)
    setShown(m.note, true, 250)
    ' The note takes the pill's place at once, as on the phone.
    setShown(m.pill, false, 0)
    m.noteTimer.control = "stop"
    ' Under 0: up until something takes it down.
    if ms < 0 then return
    if ms = 0 then ms = appPlayer().switchedNoteMs
    m.noteTimer.duration = ms / 1000
    m.noteTimer.control = "start"
end sub

' ---- skips -------------------------------------------------------------------

' Part of the game left out (a hole in what the source sent): said in the
' corner as the picture jumps, so a jump of the stream's isn't taken for one in
' the broadcast. A label rather than a spinner: nothing is loading, and a
' spinner only goes over a still picture or the poster. Only for a silent skip:
' one behind the poster has no jump to see, and one after a freeze had its
' spinner. TV only: phone and desktop
' play through hls.js, which would need its own.

' A hole StreamTask closed: said once the player gets there (checkSkips).
sub onSkipped()
    s = m.task.skipped
    if s = invalid or s.at = invalid or s.secs < appPlayer().tvSkipNoteSecs then return
    m.skips.Push(s)
end sub

sub checkSkips(position as Double)
    while m.skips.Count() > 0 and position >= m.skips[0].at
        s = m.skips.Shift()
        ' (Not one well behind: passed over with everything around it.)
        if position - s.at < 3 then showSkip(s.secs)
    end while
end sub

sub showSkip(secs as Double)
    if m.backdrop.visible or not m.recorded then return
    print logTime(); "[player] skipped "; Int(secs * 10) / 10; " s: said on screen, at "; m.video.position
    t = theme()
    m.skipNote.removeChildrenIndex(m.skipNote.getChildCount(), 0)
    ' Measured first, then the background, then the text over it (showNote).
    l = mkLabel(m.skipNote, playerText("tvSkipped").Replace("{n}", Int(secs + 0.5).ToStr()), bodyFont(28), t.text, 0, 0, 0, 56)
    w = l.boundingRect().width + 48
    m.skipNote.removeChild(l)
    x = 1920 - 60 - w
    mkCard(m.skipNote, x, 54, w, 56, overlayColor(), "chip")
    l.translation = [x + 24, 54]
    m.skipNote.appendChild(l)
    placeSkip()
    setShown(m.skipNote, true, 250)
    m.skipTimer.control = "stop"
    m.skipTimer.control = "start"
end sub

' Below the title bar while that's up.
sub placeSkip()
    y = 0
    if m.bar.shown then y = 120
    m.skipNote.translation = [0, y]
end sub

sub onSkipTimer()
    setShown(m.skipNote, false, 250)
end sub

' The player starting over: positions count afresh.
sub clearSkips()
    m.skips = []
    m.cutSecs = 0
    m.skipTimer.control = "stop"
    setShown(m.skipNote, false, 0)
end sub

' ---- the stream picked, back ---------------------------------------------------

' Fallen back from the stream picked: every tvBackCheckMs, a browser session in
' the background (MintTask, probe) looks for a working playlist on its page, as
' when finding a new link, and closes again. tvBackChecks in a row and it's
' offered (offerBack): a note, "NFL RedZone (HD) is back · OK to switch", that
' stays up by itself until the user brings up the title bar (any button but
' OK) and leaves it; from then on it comes and goes with the bar. OK while
' it's up goes back. (Up only 8 s, it was easy to miss, and finding it meant
' bringing up the bar to look, 2026-12-14.)
' Offered, not switched to: switching is a fresh start, poster and fill, and
' the user would rather no spinners once live. (RedZone's HD feed was gone
' for ~10 minutes, 2026-11-01 15:26, the fallback on 540p, and the user had to
' keep trying it by hand.) TV only: phone and desktop have no stream server
' to look with (the page has to run to hand out its playlist), and their
' quality-up button already sits where the offer would. If the stream fallen
' back to stalls too, the outage was theirs together, not the picked one's: it
' goes back once it works, without asking (onBackResult).
sub startBackWatch()
    m.backOk = 0
    m.backReady = false
    m.backOffered = false
    m.backSticky = false
    m.backDismissed = false
    m.backTimer.control = "stop"
    m.backTimer.control = "start"
end sub

sub stopBackWatch()
    m.backTimer.control = "stop"
    if m.backTask <> invalid then
        m.backTask.unobserveField("result")
        m.backTask.quit = true
        m.backTask = invalid
    end if
    m.backOk = 0
    m.backReady = false
end sub

sub onBackTimer()
    if m.backTask <> invalid or m.picked = invalid then return
    m.backTask = CreateObject("roSGNode", "MintTask")
    m.backTask.driver = getDriver()
    m.backTask.embedUrl = m.picked.embedUrl
    m.backTask.probe = true
    m.backTask.observeField("result", "onBackResult")
    m.backTask.control = "run"
end sub

sub onBackResult()
    if m.backTask = invalid then return
    r = m.backTask.result
    m.backTask.unobserveField("result")
    m.backTask = invalid
    ok = r <> invalid and r.ok <> invalid
    if ok then m.backOk = m.backOk + 1 else m.backOk = 0
    print logTime(); "[player] "; streamLabel(m.picked); " back? "; ok; " ("; m.backOk; " in a row)"
    if m.backOk >= appPlayer().tvBackChecks and m.sharedOutage then
        ' Not its own failing but an outage the fallback had too (every feed
        ' of the game stopped getting video at once, then all came back,
        ' 2026-11-21 22:51-22:56): back to it without asking, as if it had
        ' never gone. (The offer that evening went by unseen while the
        ' fallback started repeating itself.)
        print logTime(); "[player] back to "; streamLabel(m.picked); " by itself: the outage was shared"
        switchTo(m.picked, false)
        return
    else if m.backOk >= appPlayer().tvBackChecks then
        offerBack()
    else if m.backReady then
        withdrawBack()
    end if
    ' Still looked for once offered: one failed look takes the offer back.
    m.backTimer.control = "start"
end sub

' The stream picked failed a look after being offered: no longer offered (nor
' its note, if up) until tvBackChecks in a row again, then offered afresh.
sub withdrawBack()
    m.backReady = false
    m.backOffered = false
    m.backSticky = false
    if m.backNote and m.note.shown then setShown(m.note, false, 250)
    m.backNote = false
end sub

sub offerBack()
    if m.backReady then return
    m.backReady = true
    ' It works again: no longer "Failed … ago" in the row.
    clearFailed(m.picked.embedUrl)
    if not m.backOffered then
        m.backOffered = true
        ' Left once already: with the bar only (showBar).
        if not m.backDismissed then
            m.backSticky = true
            showBackNote(-1)
        end if
    end if
end sub

sub showBackNote(ms as Integer)
    showNote(playerText("streamBack", streamLabel(m.picked)) + " · " + playerText("tvBackKeys"), ms)
    m.backNote = true
end sub

sub onNoteTimer()
    ' Another note was over the offer that stays up: the offer back.
    if m.backSticky and m.backReady then
        showBackNote(-1)
        return
    end if
    setShown(m.note, false, 250)
    if m.bar.shown then setShown(m.pill, not m.rowOpen and hasRow(), 0)
end sub

' In or out over [ms] (150, the note 250), as the phone and desktop apps'
' AnimatedOpacity: `shown` is what's meant, and `visible` stays on until a
' fade out has ended. The row comes and goes at once, as it does there.
sub setShown(node as Object, on as Boolean, ms = 150 as Integer)
    if node.shown = on then return
    node.shown = on
    f = fader(node)
    f.anim.control = "stop"
    target = 0.0
    if on then target = 1.0
    ' No fade: at once.
    if ms <= 0 then
        node.opacity = target
        node.visible = on
        return
    end if
    if on then node.visible = true
    f.anim.duration = ms / 1000
    f.interp.keyValue = [node.opacity, target]
    f.anim.control = "start"
end sub

function fader(node as Object) as Object
    if m.faders = invalid then m.faders = {}
    f = m.faders[node.id]
    if f = invalid then
        a = m.top.createChild("Animation")
        a.repeat = false
        a.easeFunction = "linear"
        i = a.createChild("FloatFieldInterpolator")
        i.key = [0.0, 1.0]
        i.fieldToInterp = node.id + ".opacity"
        a.observeField("state", "onFadeState")
        f = {anim: a, interp: i, node: node}
        m.faders[node.id] = f
    end if
    return f
end function

' A fade out that ran to the end: off. (Stopping one part-way, to turn back,
' also reports "stopped"; the opacity tells them apart.)
sub onFadeState(ev as Object)
    a = ev.getRoSGNode()
    if a.state <> "stopped" then return
    for each k in m.faders
        f = m.faders[k]
        if f.anim.isSameNode(a) and not f.node.shown and f.node.opacity < 0.01 then f.node.visible = false
    end for
end sub

' The Streams pill: with the title bar, bottom centre; Down opens the row.
sub renderPill()
    t = theme()
    m.pill.removeChildrenIndex(m.pill.getChildCount(), 0)
    l = mkLabel(m.pill, playerText("streamsPill"), bodyFont(28), t.text, 0, 0, 0, 56)
    lw = l.boundingRect().width
    m.pill.removeChild(l)
    ' The phone's proportions (12 before the icon, 6 between, 16 after the
    ' text, at 13 px text), scaled to 28 px text.
    w = 26 + 36 + 13 + lw + 34
    x = (1920 - w) / 2
    mkCard(m.pill, x, 1000, w, 56, overlayColor(), "chip")
    mkPoster(m.pill, "pkg:/images/icons/" + appPlayerIcons().streamsPill + ".png", x + 26, 1000 + 10, 36, 36, t.text)
    l.translation = [x + 26 + 36 + 13, 1000]
    m.pill.appendChild(l)
end sub

' Buffering while the video keeps coming: the player is stuck, not waiting.
' Seen after the source stalled and came back with a jump in the picture's
' clock (6 to 16 s): the player took segment after segment without playing
' until the 20 s stall reconnected, then held back 12 s (~45 s of spinner,
' 2026-10-15). Starting the player again on the newest segments plays in a
' moment, with no new browser session and no hold back. Stuck means it has
' been given 15 s of video since the spinner came (stuck it took 18-21 s; a
' healthy start plays after ~12). (Segments downloaded and not asked for
' don't say it: some it never asks for, and counting them restarted it 3 s
' into a plain source stall, which helped nothing.) Once per spell of buffering; if that doesn't help,
' the stall reconnects as before.
sub onStuck()
    if m.video.state <> "buffering" or m.task = invalid then
        m.stuck.control = "stop"
        return
    end if
    took = m.task.servedSecs - m.servedAtBuffering
    ' And still not playing 2 s on: after a dry spell the source can come back
    ' with several segments at once, the 15 s arriving in a moment, and a
    ' player that plays on by itself does within ~1 s of them (2026-10-18).
    if took < 15 then
        m.tookAt = invalid
        return
    end if
    if m.tookAt = invalid then m.tookAt = CreateObject("roTimespan")
    if m.tookAt.TotalSeconds() < 2 then return
    m.tookAt = invalid
    m.stuck.control = "stop"
    m.restarted = true
    print logTime(); "[player] stuck: "; Int(took); " s of video taken without playing; starting the player again"
    restartAtLive(false)
end sub

' Short of picture mid-game (spinning, or paused before running dry) and the
' player asks for nothing at all: no playlist, no segment, and none still
' being answered (StreamTask's asks). After ppv's clock went back it stopped
' asking, the proxy (which fetches only when asked) went quiet with it, and the
' 20 s stall and a full reconnect followed: 54 s off the picture with the
' source answering all along (2026-11-01 16:21). Started again
' at live on the same link after tvQuietRestartMs instead, or 2 segment
' lengths if longer (a healthy player's requests came up to 6.3 s apart on NFL
' Network's ~4.8 s segments, 2026-11-04). Once per spell, as onStuck; if it doesn't
' help, the stall reconnects as before.
sub checkQuiet()
    n = m.task.asks
    if n <> m.asksSeen then
        m.asksSeen = n
        m.quietSince.Mark()
        return
    end if
    ' Paused before running dry too (where it went quiet at 16:21): paused, the
    ' player still asks, which is how the cushion fills. Not while filling at
    ' the start (its buffer can be full) or holding.
    waiting = m.video.state = "buffering" or (m.dryPaused and not m.fillAll)
    if not waiting or not m.recorded or m.restarted or m.startFill or m.holding then return
    ms = m.quietSince.TotalMilliseconds()
    limit = appPlayer().tvQuietRestartMs
    if m.task.segSecs * 2000 > limit then limit = m.task.segSecs * 2000
    if ms < limit then return
    m.restarted = true
    m.stuck.control = "stop"
    print logTime(); "[player] the player asked for nothing for "; ms / 1000; " s (limit "; limit / 1000; ") while short of picture: starting it again at live"
    restartAtLive(false)
end sub

' The same proxy, listing only its newest few segments (trim), so the player
' starts at live: no new browser session, no hold back.
sub restartAtLive(skipShown as Boolean)
    url = m.video.content.url
    ' Not under a hold still going: its black cover stayed up over the new
    ' player, sound and no picture, until its timer ran out (2026-10-25).
    if m.holding then endHold()
    ' (startedAgain and the trim come once the old player's stopped, in onSwap:
    ' a playlist it fetched meanwhile would have taken the newest few meant for
    ' the new one.)
    m.swapTrim = true
    m.task.skipSecs = 0
    m.afterRestart = true
    ' At the edge again: only the hold it's about to do (rampUp) is banked,
    ' and the steps start small again.
    if m.holdPending then m.banked = m.holdBack else m.banked = 0
    m.ramp = 4
    m.spellPos = invalid
    m.replayCheck.control = "stop"
    ' Past what it showed (see onVideoState), after a jump: it was playing. Not
    ' when stuck: it showed none of what it took, and that's game not yet seen.
    m.skipAfterStart = skipShown
    if m.dryPaused then endDryPause()
    ' The poster: stopped, the player shows nothing until the new one buffers,
    ' which was black for a moment (2026-10-29 22:39:01).
    startOver(url)
end sub

' The source came back with its picture's clock far ahead (an 80 s jump after
' an ~85 s outage, 2026-10-17): the player raced through what it had, stuck,
' buffered, then asked again for segments it had already played, a replay.
' Small jumps it plays straight over, and one it runs dry at is onStuck's.
' Started again on the newest segments, as onStuck does, it plays on at live.
' Once for a jump: its next segment, finishing out of order, reports it too.
sub onJumped()
    if m.task = invalid or m.video.content = invalid then return
    now = CreateObject("roDateTime").AsSeconds()
    if m.jumpedAt <> invalid and now - m.jumpedAt < 15 then return
    m.jumpedAt = now
    ' Missed from the playlist while it plays with a few seconds in hand, it
    ' plays straight over the jump, the picture cutting ahead (twice in two
    ' staged 20 s gaps, 3.9 and 5.5 s in hand, 2026-11-18). Started again,
    ' it threw away what it had behind the poster (17 s, 2026-11-16 23:03).
    ' At the edge it takes what comes after the gap and doesn't play (staged
    ' too, buffering: the stall's reconnect 20 s on), so it starts again
    ' there. Clock jumps start again as before: those it raced over (TNF).
    ahead = m.task.servedSecs - m.served0 - m.video.position
    if m.task.jumpKind = "list" and m.video.state = "playing" and not m.dryPaused and ahead >= 3 then
        print logTime(); "[player] the picture jumped "; Int(m.task.jumped); " s ahead; "; ahead; " s in hand, playing on over it"
        return
    end if
    print logTime(); "[player] the picture jumped "; Int(m.task.jumped); " s ahead; starting the player again at live"
    restartAtLive(true)
end sub

' Segments missed short of a jump (10-20 s), while paused at the edge before
' running dry: the player doesn't go on over the gap from there either, but
' takes nothing more until the stall's reconnect (2026-11-08 14:10: 18 s
' missed, 20 s more spinner, then a full reconnect). With ~2 s left there's
' nothing to throw away, so it starts again at live, as for a jump.
sub onGap()
    ' (Not in a start's fill: a restart already, gone segments went on adding
    ' up and it would start again every 15 s for as long as they're gone.)
    if m.task = invalid or m.video.content = invalid or not m.dryPaused or m.fillAll then return
    if m.task.gap < 10 then return
    now = CreateObject("roDateTime").AsSeconds()
    if m.jumpedAt <> invalid and now - m.jumpedAt < 15 then return
    m.jumpedAt = now
    print logTime(); "[player] "; Int(m.task.gap); " s missed or gone while paused at the edge; starting the player again at live"
    restartAtLive(true)
end sub

' A segment gone for good (StreamTask's lost: refused directly and through the
' page), and the player ran dry at it: it doesn't play over the gap, but takes
' the segments after it without playing until onStuck (15 s, 2026-10-21). So
' 2 s into the spinner, start it again at live, as onStuck would. (Seeking
' past the gap instead, to keep its picture up: the player ignored the seek
' while buffering, its position unchanged, 2026-10-22.)
sub onLost()
    m.lostAt = CreateObject("roTimespan")
    if m.video.state = "buffering" and m.recorded and not m.afterRestart then m.lostTimer.control = "start"
end sub

sub onLostTimer()
    if m.video.state <> "buffering" or m.task = invalid or m.restarted then return
    m.lostAt = invalid
    m.stuck.control = "stop"
    m.restarted = true
    print logTime(); "[player] at a segment that's gone: starting the player again"
    restartAtLive(false)
end sub

' A hole StreamTask counted as in hand (see its noteHole): left out of the
' count until the position jumps over it (onPosition). The player either
' freezes at a hole and then jumps, or plays straight across with no jump;
' counted ahead of time, the second left the count high and it ran dry, and
' placing the hole by its expected position, a few seconds off, read some
' jumps as crossings and left the count low.
sub onHole()
    h = m.task.hole
    if h = invalid or h.gap = invalid then return
    m.served0 = m.served0 + h.gap
    m.holeOwed = m.holeOwed + h.gap
end sub

' The picture moved: a freeze's spinner comes down now, not at the next check.
sub onPosition()
    p = m.video.position
    if p = m.stillPos then return
    last = m.stillPos
    m.stillPos = p
    ms = m.moved.TotalMilliseconds()
    m.moved.Mark()
    ' The position jumping ahead more than its 0.5 s step (over a hole, at once
    ' or after freezing at it): seconds it didn't play out of what it holds,
    ' counted as handed so the count doesn't fall by them. Played straight
    ' across instead, it never jumps, and the hole stays uncounted (onHole).
    if last >= 0 and not m.seeking and m.video.state = "playing" then
        ' Only as much as the holes left out account for: a jump over video
        ' it held is played out of what it holds.
        jump = p - last - 0.5
        ' At a hole left open the position jumps first, then the picture mostly
        ' stands still for as long as the hole before it cuts ahead. With a
        ' spinner over that, the skip explains itself: said, once the picture
        ' moves, only if there was none.
        if m.cutSecs > 0 and not m.stillDim then showSkip(m.cutSecs)
        m.cutSecs = 0
        if jump >= appPlayer().tvSkipNoteSecs and (m.sought = invalid or m.sought.TotalMilliseconds() > 3000) then m.cutSecs = jump + 0.25
        if jump > m.holeOwed then jump = m.holeOwed
        if jump > 0.7 then
            m.served0 = m.served0 - jump
            m.holeOwed = m.holeOwed - jump
            print logTime(); "[player] position jumped "; Int(jump * 10) / 10; " s ahead over a hole: counted as in hand"
        end if
    end if
    checkSkips(p)
    if m.video.state <> "playing" or m.holding then return
    ' (How long the picture stood, past the 0.5 s step: freezes, and how far
    ' its steps wander, for tvFreezeSpinnerMs.)
    if ms >= 650 then print logTime(); "[player] picture moving again after "; ms; " ms"
    if m.stillDim then
        m.freezeOff = CreateObject("roTimespan")
        print logTime(); "[player] picture moving: spinner down"
        m.stillDim = false
        m.dryDim.visible = false
        hideStatus()
    end if
end sub

' Every 0.1 s: the player says "playing" but the picture hasn't moved.
' Seen 2026-10-25 21:47: the source's playlist stood still, the picture
' stopped, and the player never said "buffering", so the stall reconnect
' (which starts on buffering) never came; it sat frozen until the stream was
' picked again, which played at once on a fresh link. So 10 s of it reconnects.
sub onStill()
    if m.video.state <> "playing" or m.holding or m.task = invalid then
        m.moved.Mark()
        m.stillLogged = false
        ' Whatever it went to has its own spinner (or none); the dim stays
        ' only for the pause before running dry, or a reconnect's kept picture.
        if m.stillDim then
            m.stillDim = false
            if not m.dryPaused and not m.keptPicture then m.dryDim.visible = false
        end if
        return
    end if
    ms = m.moved.TotalMilliseconds()
    ' Frozen while "playing" (the player reaching a hole a missed segment
    ' left holds the last frame and never says buffering): dimmed with the
    ' spinner, as a freeze is on phone and desktop. It shortens nothing; the
    ' user sat watching a still picture with nothing said, after a spinner
    ' had just gone (2026-11-26 13:11:56). Soon enough to read as one thing
    ' with the freeze: 1-2 s of still picture, then a spinner, was "one or
    ' the other" (2026-12-11). A step late by more than tvFreezeSpinnerMs
    ' (the player's 0.5 s and a margin) is a freeze. Never flashing: within
    ' 5 s of one coming down, the next waits for 2 s of still picture (400 ms,
    ' under the 0.5 s step, put it up and down twice a second, 2026-12-12).
    need = appPlayer().tvFreezeSpinnerMs
    if m.freezeOff <> invalid then
        if m.freezeOff.TotalMilliseconds() < 5000 then need = 2000
    end if
    if not m.stillDim and not m.dryPaused and ms >= need then
        m.stillDim = true
        m.dryDim.visible = not m.backdrop.visible
        showSpinner()
        print logTime(); "[player] picture still "; ms; " ms while playing: spinner"
    end if
    ' A freeze the player doesn't call buffering ("freeze, no spinner",
    ' 2026-11-09 14:45): what the count said, once.
    if ms >= 2000 and not m.stillLogged and not m.dryPaused then
        m.stillLogged = true
        print logTime(); "[player] picture still 2 s while playing; in hand by the count: "; m.task.servedSecs - m.served0 - m.video.position; " s ("; m.task.readySecs; " s more here)"
    end if
    if ms < 10000 then return
    m.moved.Mark()
    m.stillLogged = false
    m.stillPos = -1
    print logTime(); "[player] the picture hasn't moved in 10 s while playing"
    reconnect("The picture stopped")
end sub

' A new link found while the player spins: the stall's 20 s start again, to
' give it time to play (the stall reconnected a second after one came,
' throwing it away, 2026-10-25 14:32).
' Paused before running dry counts too: there the stall reconnected 4 s after a
' fresh link had the video coming again, adding a 6 s restart (TNF, 2026-10-29).
sub onNewLink()
    if m.video.state <> "buffering" and not m.dryPaused then return
    print logTime(); "[player] a new link: waiting for it"
    m.stall.control = "stop"
    m.stall.control = "start"
end sub

' Started at least endedAfterMinutes ago: old enough that a stream stopping and
' the game gone from the site's lists means it's over.
function gameOver() as Boolean
    began = matchSeconds(m.match)
    if began <= 0 then return false
    return nowSeconds() - began >= appPlayer().endedAfterMinutes * 60
end function

' The game is over (gameOver, its stream stalled or failing, the site no
' longer listing it): said, over the poster, and nothing more tried: no
' reconnects, fallbacks or retry round. ppv dropped a game ~3 h after its
' start, its links then "not found" on every server, and the TV spun
' through reconnects for a game that was over (2026-11-24 22:59). OK tries
' the stream once more anyway; Back leaves.
sub showEnded()
    print logTime(); "[player] the game has ended (the site no longer lists it)"
    m.checkEnded = false
    endHold()
    m.stall.control = "stop"
    m.stuck.control = "stop"
    m.retry.control = "stop"
    m.outageTimer.control = "stop"
    stopBackWatch()
    m.keptPicture = false
    m.dryDim.visible = false
    m.swapUrl = ""
    m.video.control = "stop"
    m.video.content = invalid
    if m.task <> invalid then
        m.task.unobserveField("status")
        m.task.unobserveField("error")
        m.task.unobserveField("streamUrl")
        m.task.unobserveField("quality")
        m.task.unobserveField("jumped")
        m.task.unobserveField("gap")
        m.task.unobserveField("lost")
        m.task.unobserveField("newLink")
        m.task.unobserveField("repeating")
        m.task.unobserveField("cdnCrawl")
        m.task.quit = true
        m.task = invalid
    end if
    showBackdrop()
    showFinal(playerText("gameEnded") + Chr(10) + playerText("tvEndedKeys"))
    m.canRetry = true
end sub

' The source keeps sending video it already sent (StreamTask's noteRepeat),
' through a new link if one came: the stream itself, not the server. Fallen
' back from the stream picked, back to that one (a shared outage's fallback
' did this, 2026-11-21, while the one picked worked again); else on to a
' fallback, as when reconnecting gives up.
' Segments crawling on a link just found (StreamTask's cdnCrawl): the video's
' servers, so reconnecting won't help. On the stream picked, with another to
' fall back to, it falls back now rather than after three reconnects (~3 min,
' 2026-11-30 22:48 and 22:54). Fallen back already, or with nothing else,
' reconnecting goes on as before (the fallback giving up for this would just
' go back and forth).
' Only once the player is short (crawlShort): with 12.7 s in hand, playing
' fine on segments a little over 4 s for 3 s each, it dropped HD for SD
' (2026-12-06 16:11:25). Otherwise remembered for tvCrawlHoldMs: running short
' or stalling in that time falls back then (crawlHeld).
sub onCdnCrawl()
    crawlFallBack()
end sub

' True if it fell back.
function crawlFallBack() as Boolean
    if m.task = invalid then return false
    if m.picked <> invalid and m.picked.embedUrl <> m.stream.embedUrl then return false
    other = false
    for each s in m.streams
        if s.embedUrl <> m.stream.embedUrl and not m.tried.DoesExist(s.embedUrl) then other = true
    end for
    if not other then return false
    if not crawlShort() then
        if m.crawlAt = invalid then m.crawlAt = CreateObject("roTimespan")
        m.crawlAt.Mark()
        m.crawlHeld = true
        print logTime(); "[player] "; streamLabel(m.stream); ": its video crawls on a fresh link too, but "; Int(inHand()); " s in hand: falling back only if it runs short"
        return false
    end if
    m.crawlHeld = false
    print logTime(); "[player] "; streamLabel(m.stream); ": its video crawls on a fresh link too: falling back now"
    m.restarts = 3
    reconnect("The stream's video comes too slowly")
    return true
end function

function inHand() as Float
    return m.task.servedSecs - m.served0 - m.video.position
end function

function crawlShort() as Boolean
    ' The start's fill is a pause too, but with what's in hand counted: it
    ' fell back from it with ~20 s in hand (2026-12-10 01:47:50).
    if m.video.state = "buffering" or (m.dryPaused and not m.fillAll) then return true
    return inHand() < appPlayer().tvCrawlShortSecs
end function

' A crawl remembered (onCdnCrawl) and the player now short: fall back.
function crawlDue() as Boolean
    if m.crawlHeld <> true or m.crawlAt = invalid then return false
    m.crawlHeld = false
    return m.crawlAt.TotalMilliseconds() <= appPlayer().tvCrawlHoldMs
end function

sub onRepeating()
    if m.task = invalid then return
    print logTime(); "[player] "; streamLabel(m.stream); " keeps repeating itself"
    markFailed(m.stream.embedUrl)
    if m.picked <> invalid and m.picked.embedUrl <> m.stream.embedUrl then
        print logTime(); "[player] back to "; streamLabel(m.picked)
        switchTo(m.picked, false)
        return
    end if
    ' As reconnecting gives up: the player let go first, so nothing of it
    ' plays on under the message if there's no fallback left.
    m.restarts = 3
    reconnect("The stream keeps repeating itself")
end sub

sub onStall()
    print logTime(); "[player] stalled for "; m.stall.duration; "s"
    if m.picked <> invalid and m.picked.embedUrl <> m.stream.embedUrl and not m.sharedOutage then
        print logTime(); "[player] the stream fallen back to stalled too: back to "; streamLabel(m.picked); " once it works"
        m.sharedOutage = true
    end if
    if crawlDue() then
        if crawlFallBack() then return
    end if
    reconnect("The stream stalled")
end sub

' A stall or a player error: start the stream again from scratch (a fresh
' browser session and link), as backing out and picking it again would. A short
' outage upstream otherwise leaves the player spinning after the stream is back.
' The first try is immediate, then 20s, 40s. While there's no internet the task
' says "offline" and the player just waits (onError); only tries with the
' network up count, and three of those without playback mean the stream itself
' is gone, so say so. (The phone and desktop apps heal the same way.)
sub reconnect(reason as String)
    m.nudgeServed = invalid
    m.jamSince = invalid
    m.nudgeMisses = 0
    endHold()
    hideFill()
    m.stall.control = "stop"
    m.stuck.control = "stop"
    m.retry.control = "stop"
    if m.restarts < 3 and m.video.content <> invalid then
        ' Its picture stays up, paused and dimmed under the spinner, until the
        ' new link's ready (onStreamUrl): stopped, it was black all through
        ' (user, 2026-10-28). Nothing it does counts meanwhile (onVideoState).
        if not m.keptPicture then m.video.control = "pause"
        m.keptPicture = true
        ' Over the poster (a restart that hadn't played yet) it's darkened
        ' already: dimming it again, then not once the new link came, made it
        ' darker, then lighter, through one wait (2026-11-01 13:20).
        m.dryDim.visible = not m.backdrop.visible
    else
        m.keptPicture = false
        m.dryDim.visible = false
        m.swapUrl = ""
        m.video.control = "stop"
        ' And let go of it, so none of the player's own UI (its buffering
        ' spinner) lingers under ours.
        m.video.content = invalid
    end if
    if m.task <> invalid then
        m.task.unobserveField("status")
        m.task.unobserveField("error")
        m.task.unobserveField("streamUrl")
        m.task.unobserveField("quality")
        m.task.unobserveField("jumped")
        m.task.unobserveField("gap")
        m.task.unobserveField("lost")
        m.task.unobserveField("newLink")
        m.task.unobserveField("repeating")
        m.task.unobserveField("cdnCrawl")
        m.task.quit = true
        m.task = invalid
    end if
    ' Long enough after the start that it may be over: the lists asked
    ' whether the site still has the game, each try (see showEnded).
    if gameOver() then
        m.checkEnded = true
        refreshStreams("check")
    end if
    if m.restarts >= 3 then
        print logTime(); "[player] giving up: "; reason
        failedForGood(reason)
        return
    end if
    m.restarts = m.restarts + 1
    print logTime(); "[player] reconnecting ("; m.restarts; "): "; reason
    ' The new player starts at the edge with nothing banked, and plays at
    ' once: a hold here showed its first picture dimmed and paused, one more
    ' change on screen after the frozen picture and the poster (2026-10-28).
    ' If it runs low, pausing before it runs dry banks the first step.
    m.banked = 0
    m.ramp = 4
    m.holdBack = 0
    showWorking("Reconnecting...")
    if m.restarts = 1 then
        start()
        showWorking("Reconnecting...")
    else
        m.retry.duration = 20 * (m.restarts - 1)
        m.retry.control = "start"
    end if
end sub

sub onClosing()
    endHold()
    m.outageTimer.control = "stop"
    m.stillTimer.control = "stop"
    saveBest()
    m.stall.control = "stop"
    m.stuck.control = "stop"
    m.retry.control = "stop"
    m.swapUrl = ""
    stopBackWatch()
    m.video.control = "stop"
    if m.task <> invalid then m.task.quit = true
end sub

' This screen keeps the remote rather than the Video node, so OK brings up our
' bar instead of the player's own (which never said when it hid again): OK, or
' any button but Back (which leaves), shows it for a few seconds, with the
' Streams pill. Down opens the streams row; there Left/Right move (starting on
' the first recent game), OK plays, Up or Back closes it. Play/Pause only shows
' the bar like the rest: these are live streams, and a pause would just fall
' behind live (the phone and desktop apps have no pause either).
function onKeyEvent(key as String, press as Boolean) as Boolean
    if not press then return false
    ' The stream picked is back (offerBack): OK while it's offered goes back.
    if key = "OK" and m.backReady and m.backNote and m.note.shown and not m.rowOpen then
        setShown(m.note, false, 250)
        switchTo(m.picked, false)
        showBar()
        return true
    end if
    ' Any press: the "Switched to" note has done its job, and would sit where
    ' the pill and row go. An offer that was staying up by itself now comes
    ' and goes with the bar (showBar puts it back with it).
    if m.backSticky then
        m.backSticky = false
        m.backDismissed = true
    end if
    if m.note.shown then
        setShown(m.note, false, 250)
        m.noteTimer.control = "stop"
    end if
    if m.rowOpen then
        if key = "back" or key = "up" then
            closeRow()
            showBar()
        else if key = "left" then
            if m.rowFocus > 0 then m.rowFocus = m.rowFocus - 1
            renderRow()
            showBar()
        else if key = "right" then
            if m.rowFocus < m.rowCards.Count() - 1 then m.rowFocus = m.rowFocus + 1
            renderRow()
            showBar()
        else if key = "OK" then
            if m.rowFocus >= 0 and m.rowFocus < m.rowCards.Count() then
                c = m.rowCards[m.rowFocus]
                if c.kind = "stream" then switchTo(c.stream, false) else playRecent(c.recent)
                showBar()
            end if
        else
            showBar()
        end if
        return true
    end if
    if key = "back" then return false
    ' Unavailable: OK tries the same stream again, as the phone's Retry. A
    ' source's server can come back minutes later (NFL Network, 2026-10-28).
    if key = "OK" and m.canRetry = true then
        switchTo(retryStream(), false)
        return true
    end if
    if key = "down" and m.bar.shown then
        openRow()
        return true
    end if
    showBar()
    return true
end function
